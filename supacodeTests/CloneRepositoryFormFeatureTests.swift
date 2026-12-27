import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct CloneRepositoryFormFeatureTests {
  @Test func canSubmitRequiresUrlAndLocationAndResolvesDestination() {
    var state = CloneRepositoryFormFeature.State()
    #expect(!state.canSubmit)
    state.repositoryURL = "https://github.com/org/repo.git"
    #expect(!state.canSubmit)
    state.cloneLocationPath = "/tmp/dest"
    #expect(state.canSubmit)
    #expect(state.effectiveFolderName == "repo")
    #expect(state.destinationURL?.path(percentEncoded: false) == "/tmp/dest/repo")
  }

  @Test func folderNameOverridesDerivedName() {
    var state = CloneRepositoryFormFeature.State(
      repositoryURL: "https://github.com/org/repo.git",
      cloneLocationPath: "/tmp/dest"
    )
    state.folderName = "custom"
    #expect(state.effectiveFolderName == "custom")
    #expect(state.destinationURL?.lastPathComponent == "custom")
  }

  @Test func invalidDepthBlocksSubmitWithMessage() {
    var state = CloneRepositoryFormFeature.State(
      repositoryURL: "https://github.com/org/repo.git",
      cloneLocationPath: "/tmp/dest"
    )
    state.depth = "0"
    #expect(!state.canSubmit)
    #expect(state.depthValidationMessage == "Depth must be a positive whole number.")
    state.depth = "abc"
    #expect(!state.canSubmit)
    state.depth = "5"
    #expect(state.canSubmit)
    #expect(state.depthValidationMessage == nil)
    #expect(state.parsedDepth == 5)
  }

  @Test func advancedStaysOpenWhileTheDepthIsWrong() async {
    let store = TestStore(initialState: CloneRepositoryFormFeature.State(depth: "0", showAdvancedOptions: true)) {
      CloneRepositoryFormFeature()
    }
    await store.send(.set(\.showAdvancedOptions, false))
    #expect(store.state.showAdvancedOptions)
    await store.send(.set(\.depth, "1")) { $0.depth = "1" }
    await store.send(.set(\.showAdvancedOptions, false)) { $0.showAdvancedOptions = false }
  }

  @Test func onlyAnAddressOfARepositoryIsTakenFromTheClipboard() async {
    let store = TestStore(initialState: CloneRepositoryFormFeature.State()) { CloneRepositoryFormFeature() }
    for text in ["https://example.com/news", "git status", "https://a.example/x.git and more", ""] {
      await store.send(.opened(clipboard: text))
    }
    await store.send(.opened(clipboard: " git@example.com:tools/tide-tables.git\n")) {
      $0.repositoryURL = "git@example.com:tools/tide-tables.git"
    }
    await store.send(.opened(clipboard: "https://example.com/other.git"))
  }

  @Test(
    arguments: [
      ("Receiving objects:  45% (9/20), 1.20 MiB | 2.40 MiB/s", "Cloning, 45 %"),
      ("remote: Compressing objects: 100% (50/50), done.", "Compressing objects, 100 %"),
      ("Cloning into 'repo'...", nil),
    ] as [(String, String?)])
  func progressText(line: String, text: String?) {
    #expect(RepositoryClone.progressText(line) == text)
  }

  @Test func failuresAreSaidInASentence() {
    func text(_ message: String, progress: String? = nil) -> String {
      RepositoryClone.failureText(
        GitClientError.commandFailed(command: "git clone", message: "stderr:\n\(message)"), progress: progress)
    }
    #expect(
      RepositoryClone.failureText(
        GitClientError.commandFailed(
          command: "git clone", message: "warning", allOutput: "warning\nConnection refused"), progress: nil)
        == "The server did not answer.")
    let noAccess = "There is no repository at this address, or you have no access to it."
    #expect(text("remote: Repository not found.\nfatal: repository 'https://a.example/x.git/' not found") == noAccess)
    #expect(text("git@a.example: Permission denied (publickey).") == noAccess)
    #expect(
      text("ssh: Could not resolve hostname a.example\nfatal: Could not read from remote repository.")
        == "There is no server at this address, or you are offline.")
    #expect(
      text("fatal: early EOF\nfatal: fetch-pack: invalid index-pack output", progress: "Cloning, 45 %")
        == "The connection was lost at 45 %")
    #expect(text("fatal: No space left on device", progress: "Cloning, 45 %") == "No space left on device")
    #expect(
      text("could not create work tree dir 'x': Permission denied\nfatal: cannot create it") == "cannot create it")
  }

  @Test func locationSelectedSetsPath() async {
    let store = TestStore(initialState: CloneRepositoryFormFeature.State()) {
      CloneRepositoryFormFeature()
    }
    await store.send(.locationSelected(URL(fileURLWithPath: "/tmp/code"))) {
      $0.cloneLocationPath = "/tmp/code"
    }
  }

  @Test func bindingClearsStaleValidationMessage() async {
    var initial = CloneRepositoryFormFeature.State(repositoryURL: "x")
    initial.cloneFailureMessage = "stale"
    let store = TestStore(initialState: initial) { CloneRepositoryFormFeature() }
    // What the field does when it gets the focus.
    await store.send(.binding(.set(\.repositoryURL, "x")))
    await store.send(.binding(.set(\.repositoryURL, "y"))) {
      $0.repositoryURL = "y"
      $0.cloneFailureMessage = nil
    }
  }

  @Test func cancelDelegatesCancel() async {
    let store = TestStore(initialState: CloneRepositoryFormFeature.State()) {
      CloneRepositoryFormFeature()
    }
    await store.send(.cancelButtonTapped)
    await store.receive(\.delegate)
  }
}

@MainActor
struct CloneRepositoryParentWiringTests {
  @Test func requestCloneRepositoryPresentsFormAndCancelDismisses() async {
    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.sidebarStructureAutoRecompute = false
    }
    store.exhaustivity = .off

    await store.send(.requestCloneRepository)
    #expect(store.state.cloneRepositoryForm != nil)
    await store.send(.cloneRepositoryForm(.presented(.delegate(.cancel))))
    #expect(store.state.cloneRepositoryForm == nil)
  }

  /// A store whose clone does what the test tells `stream`.
  private func makeStore(
    _ stream: AsyncThrowingStream<GitCloneEvent, Error>, terminate: @escaping @Sendable () -> Void = {},
    defaults: UserDefaults? = nil,
    saved: LockIsolated<[String]> = LockIsolated([])
  ) -> TestStoreOf<RepositoriesFeature> {
    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.sidebarStructureAutoRecompute = false
      $0.uuid = .incrementing
      if let defaults { $0.defaultAppStorage = defaults }
      $0.repositoryPersistence.loadRoots = { saved.value }
      $0.repositoryPersistence.saveRoots = { saved.setValue($0) }
      $0.gitClient.repoRoot = { $0 }
      $0.gitClient.worktrees = { _ in [] }
      $0.gitClient.clone = { _, _, _, _ in GitClone(events: stream, terminate: terminate) }
    }
    store.exhaustivity = .off
    return store
  }

  private func submit(_ store: TestStoreOf<RepositoriesFeature>) async {
    await store.send(.requestCloneRepository)
    await store.send(.cloneRepositoryForm(.presented(.binding(.set(\.repositoryURL, "https://a.example/repo.git")))))
    await store.send(.cloneRepositoryForm(.presented(.binding(.set(\.cloneLocationPath, "/tmp/dest")))))
    await store.send(.cloneRepositoryForm(.presented(.submitButtonTapped)))
    await store.receive(\.cloneRepositoryForm.delegate.clone)
  }

  private func line(_ text: String) -> GitCloneEvent { .outputLine(ShellStreamLine(source: .stderr, text: text)) }

  @Test(.dependencies) func cloneGoesOnInTheSidebarOnceTheServerAnswers() async {
    let suiteName = "clone-parent-\(UUID().uuidString)"
    let suite = UserDefaults(suiteName: suiteName)!
    defer { suite.removePersistentDomain(forName: suiteName) }
    let (stream, continuation) = AsyncThrowingStream<GitCloneEvent, Error>.makeStream()
    let saved = LockIsolated<[String]>([])
    suite.set("/tmp/known", forKey: "lastCloneLocationPath")
    let store = makeStore(stream, defaults: suite, saved: saved)
    await store.send(.requestCloneRepository)
    #expect(store.state.cloneRepositoryForm?.cloneLocationPath == "/tmp/known")
    await submit(store)
    #expect(store.state.cloneRepositoryForm?.isCloning == true)
    #expect(store.state.clones.first?.isInSidebar == false)

    continuation.yield(line("Cloning into 'repo'..."))
    continuation.yield(line("Receiving objects:  45% (9/20)"))
    await store.receive(\.clone)
    #expect(store.state.cloneRepositoryForm == nil)
    #expect(store.state.clones.first?.progress == "Cloning, 45 %")
    #expect(store.state.clones.first?.name == "repo")

    continuation.yield(.finished(directory: URL(fileURLWithPath: "/tmp/dest/repo")))
    await store.receive(\.clone)
    #expect(store.state.clones.isEmpty)
    await store.receive(\.openRepositories)
    await store.receive(\.repositoryRootsResolved)
    // Whatever ends the loading, a refresh loads it and the next launch knows it.
    #expect(store.state.repositoryRoots.map(\.path) == ["/tmp/dest/repo"])
    #expect(suite.string(forKey: "lastCloneLocationPath") == "/tmp/dest")
    await store.finish()
    #expect(saved.value == ["/tmp/dest/repo"])
  }

  @Test(.dependencies) func aFailureBeforeTheAnswerKeepsTheInput() async {
    let (stream, continuation) = AsyncThrowingStream<GitCloneEvent, Error>.makeStream()
    let store = makeStore(stream)
    await submit(store)
    continuation.finish(throwing: GitClientError.commandFailed(command: "git clone", message: "Repository not found"))
    await store.receive(\.clone)
    let form = store.state.cloneRepositoryForm
    #expect(form?.repositoryURL == "https://a.example/repo.git")
    #expect(form?.canSubmit == true)
    #expect(form?.cloneFailureMessage == "There is no repository at this address, or you have no access to it.")
    #expect(store.state.clones.isEmpty)
  }

  @Test(.dependencies) func aFailureOnTheWayStaysInTheSidebarUntilTriedAgainOrTakenOff() async {
    let (stream, continuation) = AsyncThrowingStream<GitCloneEvent, Error>.makeStream()
    let store = makeStore(stream)
    await submit(store)
    continuation.yield(line("Receiving objects:  45% (9/20)"))
    await store.receive(\.clone)
    continuation.finish(throwing: GitClientError.commandFailed(command: "git clone", message: "fatal: early EOF"))
    await store.receive(\.clone)
    let clone = store.state.clones[0]
    #expect(clone.failure == "The connection was lost at 45 %")

    await store.send(.clone(clone.id, .retryTapped))
    #expect(store.state.clones[id: clone.id]?.isRunning == true)
    #expect(store.state.clones[id: clone.id]?.isInSidebar == true)
    // The stream of the test has ended, so this fails at once.
    await store.receive(\.clone)
    await store.send(.clone(clone.id, .cancelTapped))
    #expect(store.state.clones.isEmpty)
    await store.finish()
  }

  @Test(.dependencies, arguments: [false, true])
  func cancelKeepsTheFolderTakenUntilGitHasEnded(inSheet: Bool) async {
    let (stream, continuation) = AsyncThrowingStream<GitCloneEvent, Error>.makeStream()
    let asked = AsyncStream<Void>.makeStream()
    let store = makeStore(stream, terminate: { asked.continuation.finish() })
    await submit(store)
    if inSheet {
      await store.send(.cloneRepositoryForm(.presented(.cancelButtonTapped)))
      await store.receive(\.cloneRepositoryForm.delegate.cancel)
      await store.receive(\.clone)
    } else {
      continuation.yield(line("Receiving objects:  45% (9/20)"))
      await store.receive(\.clone)
      await store.send(.clone(store.state.clones[0].id, .cancelTapped))
    }
    for await _ in asked.stream {}
    #expect(store.state.cloneRepositoryForm == nil)
    #expect(store.state.clones.first?.subtitle == "Cancelling…")
    #expect(store.state.clones.first?.isInSidebar == true)
    await submit(store)
    #expect(store.state.clones.count == 1)

    continuation.finish(throwing: CancellationError())
    await store.receive(\.clone)
    #expect(store.state.clones.isEmpty)
    await store.finish()
  }

  @Test(.dependencies) func twoThatOpenAtOnceAreBothKept() async {
    let saved = LockIsolated<[String]>([])
    let store = makeStore(AsyncThrowingStream { $0.finish() }, saved: saved)
    // The second ends the loading of the first.
    await store.send(.repositoryRootsResolved([URL(filePath: "/tmp/one")], invalidRoots: []))
    await store.send(.repositoryRootsResolved([URL(filePath: "/tmp/two")], invalidRoots: []))
    await store.finish()
    #expect(saved.value == ["/tmp/one", "/tmp/two"])
    await store.skipReceivedActions()
    #expect(store.state.repositoryRoots.map(\.path) == ["/tmp/one", "/tmp/two"])

    // One still loading survives the removal of another.
    await store.send(.repositoryRootsResolved([URL(filePath: "/tmp/three")], invalidRoots: []))
    await store.send(.removeFailedRepository(RepositoryID("/tmp/one")))
    await store.finish()
    #expect(saved.value == ["/tmp/two", "/tmp/three"])
  }

  @Test(.dependencies) func aSecondCloneIntoTheSameFolderIsRefused() async {
    let (stream, continuation) = AsyncThrowingStream<GitCloneEvent, Error>.makeStream()
    let store = makeStore(stream)
    await submit(store)
    continuation.yield(line("Receiving objects:  45% (9/20)"))
    await store.receive(\.clone)
    await submit(store)
    #expect(store.state.clones.count == 1)
    #expect(store.state.cloneRepositoryForm?.isCloning == false)
    #expect(
      store.state.cloneRepositoryForm?.cloneFailureMessage == "Supacode is already cloning into this folder.")
    await store.send(.clone(store.state.clones[0].id, .cancelTapped))
    continuation.finish(throwing: CancellationError())
    await store.finish()
  }

  @Test func seedsHomeWhenNoLastUsedLocation() async {
    let suiteName = "clone-seed-empty-\(UUID().uuidString)"
    let suite = UserDefaults(suiteName: suiteName)!
    defer { suite.removePersistentDomain(forName: suiteName) }
    let store = TestStore(initialState: RepositoriesFeature.State()) {
      RepositoriesFeature()
    } withDependencies: {
      $0.sidebarStructureAutoRecompute = false
      $0.defaultAppStorage = suite
    }
    store.exhaustivity = .off

    await store.send(.requestCloneRepository)
    #expect(
      store.state.cloneRepositoryForm?.cloneLocationPath
        == FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
    )
  }
}
