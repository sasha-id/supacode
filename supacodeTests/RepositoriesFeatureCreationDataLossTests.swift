import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import Sharing
import SupacodeSettingsShared
import Testing

@testable import supacode

/// End to end against real git, the bundled `wt`, and the real filesystem: a failed creation
/// must never destroy data it didn't create.
@MainActor
@Suite(.dependency(\.date, .constant(Date(timeIntervalSince1970: 1_000))))
struct RepositoriesFeatureCreationDataLossTests {
  private struct Sandbox {
    let root: URL
    let repoURL: URL
    let baseDirectory: URL

    init() async throws {
      root = URL(filePath: "/tmp", directoryHint: .isDirectory)
        .appending(path: "creation-e2e-\(UUID().uuidString)", directoryHint: .isDirectory)
      repoURL = root.appending(path: "repo", directoryHint: .isDirectory)
      try FileManager.default.createDirectory(at: repoURL, withIntermediateDirectories: true)
      let repoPath = repoURL.path(percentEncoded: false)
      try await Self.git(["init", "-b", "main", repoPath])
      try await Self.git(["-C", repoPath, "config", "user.email", "test@example.com"])
      try await Self.git(["-C", repoPath, "config", "user.name", "Test User"])
      try await Self.git(["-C", repoPath, "commit", "--allow-empty", "-m", "init"])
      baseDirectory = SupacodePaths.worktreeBaseDirectory(
        for: repoURL,
        globalDefaultPath: root.appending(path: "base").path(percentEncoded: false),
        repositoryOverridePath: nil
      )
    }

    func cleanup() {
      try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    static func git(_ arguments: [String]) async throws -> String {
      let process = Process()
      process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
      process.arguments = arguments
      process.environment = ProcessInfo.processInfo.environment.merging([
        "GIT_CONFIG_GLOBAL": "/dev/null",
        "GIT_CONFIG_SYSTEM": "/dev/null",
      ]) { _, override in override }
      let pipe = Pipe()
      process.standardOutput = pipe
      process.standardError = pipe
      try await process.runToExit()
      let output = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
      guard process.terminationStatus == 0 else {
        throw GitClientError.commandFailed(command: "git \(arguments.joined(separator: " "))", message: output)
      }
      return output
    }
  }

  private func makeStore(sandbox: Sandbox, worktrees: [Worktree]) -> TestStoreOf<RepositoriesFeature> {
    let repository = Repository(
      id: RepositoryID(sandbox.repoURL.path(percentEncoded: false)),
      rootURL: sandbox.repoURL,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: worktrees)
    )
    var state = RepositoriesFeature.State()
    state.repositories = IdentifiedArray(uniqueElements: [repository])
    state.repositoryRoots = [repository.rootURL]
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient = .liveValue
    }
    store.exhaustivity = .off
    return store
  }

  private func makeWorktree(at url: URL, branch: String, sandbox: Sandbox) -> Worktree {
    Worktree(
      location: .local(workingDirectory: url, repositoryRoot: sandbox.repoURL),
      kind: .git,
      name: branch,
      detail: "",
      createdAt: nil
    )
  }

  @Test(.dependencies) func branchPrefixFailureKeepsNestedWorktrees() async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    useSandboxBase(sandbox)
    let nestedURL = sandbox.baseDirectory.appending(path: "experiments/a", directoryHint: .isDirectory)
    try await Sandbox.git([
      "-C", sandbox.repoURL.path(percentEncoded: false), "worktree", "add", "-b", "experiments/a",
      nestedURL.path(percentEncoded: false),
    ])
    let uncommitted = nestedURL.appending(path: "uncommitted.txt")
    try "precious".write(to: uncommitted, atomically: true, encoding: .utf8)
    let store = makeStore(
      sandbox: sandbox,
      worktrees: [
        makeWorktree(at: sandbox.repoURL, branch: "main", sandbox: sandbox),
        makeWorktree(at: nestedURL, branch: "experiments/a", sandbox: sandbox),
      ]
    )

    await store.send(
      .createWorktreeInRepository(
        repositoryID: RepositoryID(sandbox.repoURL.path(percentEncoded: false)),
        nameSource: .explicit("experiments"),
        baseRefSource: .repositorySetting,
        fetchOrigin: false
      )
    )
    await store.receive(\.createRandomWorktreeFailed, timeout: HangGuard.duration)
    await store.finish(timeout: HangGuard.duration)

    #expect(FileManager.default.fileExists(atPath: uncommitted.path(percentEncoded: false)))
  }

  @Test(.dependencies) func failureWithPathOverrideKeepsUnrelatedFolderAtDefaultPath() async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    useSandboxBase(sandbox)
    // An unrelated folder sits where the default placement would go; the creation targets elsewhere.
    let unrelated = sandbox.baseDirectory.appending(path: "feature", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: unrelated, withIntermediateDirectories: true)
    let keep = unrelated.appending(path: "keep.txt")
    try "precious".write(to: keep, atomically: true, encoding: .utf8)
    let store = makeStore(
      sandbox: sandbox,
      worktrees: [makeWorktree(at: sandbox.repoURL, branch: "main", sandbox: sandbox)]
    )

    await store.send(
      .createWorktreeInRepository(
        repositoryID: RepositoryID(sandbox.repoURL.path(percentEncoded: false)),
        nameSource: .explicit("feature"),
        // An unresolvable base ref makes `wt` fail after the name is chosen.
        baseRefSource: .explicit("does-not-exist"),
        fetchOrigin: false,
        placement: WorktreePlacementOverride(
          path: sandbox.root.appending(path: "elsewhere").path(percentEncoded: false))
      )
    )
    await store.receive(\.createRandomWorktreeFailed, timeout: HangGuard.duration)
    await store.finish(timeout: HangGuard.duration)

    #expect(FileManager.default.fileExists(atPath: keep.path(percentEncoded: false)))
  }

  private func useSandboxBase(_ sandbox: Sandbox) {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock {
      $0.global.defaultWorktreeBaseDirectoryPath = sandbox.root.appending(path: "base").path(percentEncoded: false)
      $0.global.copyIgnoredOnWorktreeCreate = false
      $0.global.copyUntrackedOnWorktreeCreate = false
    }
  }

  private func branchExists(_ name: String, in sandbox: Sandbox) async throws -> Bool {
    let output = try await Sandbox.git([
      "-C", sandbox.repoURL.path(percentEncoded: false), "for-each-ref", "--format=%(refname)", "refs/heads/\(name)",
    ])
    return output.trimmingCharacters(in: .whitespacesAndNewlines) == "refs/heads/\(name)"
  }

  @Test(.dependencies) func failureAfterWorktreeAddKeepsWhatGitCreated() async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    useSandboxBase(sandbox)
    // A failing post-checkout hook leaves git's worktree registered while `wt` exits non-zero.
    let hook = sandbox.repoURL.appending(path: ".git/hooks/post-checkout")
    try FileManager.default.createDirectory(at: hook.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "#!/bin/sh\nexit 1\n".write(to: hook, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path(percentEncoded: false))
    let store = makeStore(
      sandbox: sandbox,
      worktrees: [makeWorktree(at: sandbox.repoURL, branch: "main", sandbox: sandbox)]
    )

    await store.send(
      .createWorktreeInRepository(
        repositoryID: RepositoryID(sandbox.repoURL.path(percentEncoded: false)),
        nameSource: .explicit("feature"),
        baseRefSource: .repositorySetting,
        fetchOrigin: false
      )
    )
    await store.receive(\.createRandomWorktreeFailed, timeout: HangGuard.duration)
    await store.receive(\.repositoriesLoaded, timeout: HangGuard.duration)
    await store.finish(timeout: HangGuard.duration)

    let created = sandbox.baseDirectory.appending(path: "feature", directoryHint: .isDirectory)
    #expect(FileManager.default.fileExists(atPath: created.path(percentEncoded: false)))
    #expect(store.state.repositories.first?.worktrees.contains { $0.name == "feature" } == true)
    #expect(try await branchExists("feature", in: sandbox))
  }

  @Test(.dependencies) func failureOnOccupiedFolderKeepsIt() async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    useSandboxBase(sandbox)
    let occupied = sandbox.baseDirectory.appending(path: "feature", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: occupied, withIntermediateDirectories: true)
    let keep = occupied.appending(path: "keep.txt")
    try "precious".write(to: keep, atomically: true, encoding: .utf8)
    let store = makeStore(
      sandbox: sandbox,
      worktrees: [makeWorktree(at: sandbox.repoURL, branch: "main", sandbox: sandbox)]
    )

    await store.send(
      .createWorktreeInRepository(
        repositoryID: RepositoryID(sandbox.repoURL.path(percentEncoded: false)),
        nameSource: .explicit("feature"),
        baseRefSource: .repositorySetting,
        fetchOrigin: false
      )
    )
    await store.receive(\.createRandomWorktreeFailed, timeout: HangGuard.duration)
    await store.finish(timeout: HangGuard.duration)

    #expect(FileManager.default.fileExists(atPath: keep.path(percentEncoded: false)))
  }

  /// Git accepts an empty folder, and the cancel would then remove it.
  @Test(.dependencies, arguments: [true, false])
  func aNewBranchNeverTakesAnEmptyFolder(isCancelled: Bool) async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    useSandboxBase(sandbox)
    let folder = sandbox.baseDirectory.appending(path: "feature", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let store = makeReuseStore(sandbox)
    let pendingID = WorktreeID("\(WorktreeID.pendingPrefix)empty-folder")
    let release = holdNameCheck(of: store)

    await store.send(createFeature(in: sandbox, pendingID: pendingID))
    if isCancelled { await store.send(.cancelPendingWorktree(pendingID)) }
    release.finish()
    await store.receive(\.createRandomWorktreeFailed, timeout: HangGuard.duration)
    await store.finish(timeout: HangGuard.duration)

    #expect(store.state.messages.first?.detail?.contains("already exists") == (isCancelled ? nil : true))
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false)).isEmpty)
    #expect(try await !branchExists("feature", in: sandbox))
  }

  /// Somebody else makes the branch, with or without a worktree, between the check and `wt`.
  @Test(.dependencies, arguments: [true, false], [true, false])
  func aBranchMadeAfterTheCheckIsNeverAdopted(hasWorktree: Bool, isCancelled: Bool) async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    useSandboxBase(sandbox)
    let other = sandbox.root.appending(path: "other", directoryHint: .isDirectory)
    let uncommitted = other.appending(path: "uncommitted.txt")
    let repoPath = sandbox.repoURL.path(percentEncoded: false)
    let store = makeReuseStore(sandbox)
    let pendingID = WorktreeID("\(WorktreeID.pendingPrefix)new-race")
    let release = holdNameCheck(of: store)
    store.dependencies.gitClient.isBareRepository = { _ in
      if hasWorktree {
        try await Sandbox.git([
          "-C", repoPath, "worktree", "add", "-b", "feature", other.path(percentEncoded: false),
        ])
        try "precious".write(to: uncommitted, atomically: true, encoding: .utf8)
      } else {
        try await Sandbox.git(["-C", repoPath, "branch", "feature"])
      }
      return false
    }

    // With a folder of its own, `wt` checks out a branch that exists.
    await store.send(
      createFeature(
        in: sandbox, pendingID: pendingID, placement: WorktreePlacementOverride(name: "mine", path: nil)))
    if isCancelled { await store.send(.cancelPendingWorktree(pendingID)) }
    release.finish()
    await store.receive(\.createRandomWorktreeFailed, timeout: HangGuard.duration)
    await store.finish(timeout: HangGuard.duration)

    #expect(FileManager.default.fileExists(atPath: uncommitted.path(percentEncoded: false)) == hasWorktree)
    #expect(try await branchExists("feature", in: sandbox))
  }

  /// The checkout hook stands for whoever works in the worktree while its creation still runs.
  @Test(.dependencies) func aCancelledCreationKeepsFilesMadeSince() async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    useSandboxBase(sandbox)
    let hook = sandbox.repoURL.appending(path: ".git/hooks/post-checkout")
    try FileManager.default.createDirectory(at: hook.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "#!/bin/sh\necho precious > notes.txt\n".write(to: hook, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path(percentEncoded: false))
    let store = makeReuseStore(sandbox)
    let pendingID = WorktreeID("\(WorktreeID.pendingPrefix)cancelled-work")
    let release = holdNameCheck(of: store)

    await store.send(createFeature(in: sandbox, pendingID: pendingID))
    await store.send(.cancelPendingWorktree(pendingID))
    release.finish()
    await store.receive(\.createRandomWorktreeSucceeded, timeout: HangGuard.duration)
    await store.receive(\.showMessage, timeout: HangGuard.duration)
    await store.finish(timeout: HangGuard.duration)

    let notes = sandbox.baseDirectory.appending(path: "feature/notes.txt").path(percentEncoded: false)
    #expect(FileManager.default.fileExists(atPath: notes))
    #expect(store.state.messages.first?.title == "Cancelled worktree kept")
  }

  private func createFeature(
    in sandbox: Sandbox, pendingID: Worktree.ID, placement: WorktreePlacementOverride? = nil
  ) -> RepositoriesFeature.Action {
    .createWorktreeInRepository(
      repositoryID: RepositoryID(sandbox.repoURL.path(percentEncoded: false)), nameSource: .explicit("feature"),
      baseRefSource: .repositorySetting, fetchOrigin: false, placement: placement, pendingID: pendingID)
  }

  /// Until the result is finished, so that a cancel is in before the creation can settle.
  private func holdNameCheck(of store: TestStoreOf<RepositoriesFeature>) -> AsyncStream<Void>.Continuation {
    let (released, continuation) = AsyncStream.makeStream(of: Void.self)
    let localBranchNames = store.dependencies.gitClient.localBranchNames
    store.dependencies.gitClient.localBranchNames = { root in
      for await _ in released {}
      return try await localBranchNames(root)
    }
    return continuation
  }

  @Test(.dependencies) func ownCommitsAreOnlyThoseNoOtherRefHolds() async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    let repoPath = sandbox.repoURL.path(percentEncoded: false)
    let worktree = makeWorktree(at: sandbox.repoURL, branch: "feature", sandbox: sandbox)
    try await Sandbox.git(["-C", repoPath, "checkout", "-b", "feature"])
    #expect(try await !GitClient().branchHasOwnCommits(worktree))
    try await Sandbox.git(["-C", repoPath, "commit", "--allow-empty", "-m", "work"])
    #expect(try await GitClient().branchHasOwnCommits(worktree))
  }

  @Test(.dependencies) func aBranchHiddenByATagIsNeverHandedToACancel() async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    useSandboxBase(sandbox)
    // A tag of the same name once hid the branch from the name check, so `wt` returned its worktree.
    let existing = sandbox.root.appending(path: "existing", directoryHint: .isDirectory)
    let repoPath = sandbox.repoURL.path(percentEncoded: false)
    try await Sandbox.git([
      "-C", repoPath, "worktree", "add", "-b", "feature", existing.path(percentEncoded: false),
    ])
    try await Sandbox.git(["-C", repoPath, "tag", "feature"])
    let uncommitted = existing.appending(path: "uncommitted.txt")
    try "precious".write(to: uncommitted, atomically: true, encoding: .utf8)
    let store = makeStore(
      sandbox: sandbox,
      worktrees: [makeWorktree(at: sandbox.repoURL, branch: "main", sandbox: sandbox)]
    )
    let pendingID = WorktreeID("\(WorktreeID.pendingPrefix)creation-adopted")
    // Hold the name check until the cancel is in, so the creation can't settle first.
    let (cancelled, cancelledContinuation) = AsyncStream.makeStream(of: Void.self)
    let localBranchNames = store.dependencies.gitClient.localBranchNames
    store.dependencies.gitClient.localBranchNames = { root in
      for await _ in cancelled {}
      return try await localBranchNames(root)
    }

    await store.send(
      .createWorktreeInRepository(
        repositoryID: RepositoryID(repoPath),
        nameSource: .explicit("feature"),
        baseRefSource: .repositorySetting,
        fetchOrigin: false,
        pendingID: pendingID
      )
    )
    await store.send(.cancelPendingWorktree(pendingID))
    cancelledContinuation.finish()
    await store.receive(\.createRandomWorktreeFailed, timeout: HangGuard.duration)
    await store.finish(timeout: HangGuard.duration)

    #expect(FileManager.default.fileExists(atPath: uncommitted.path(percentEncoded: false)))
    #expect(try await branchExists("feature", in: sandbox))
  }

  @Test(.dependencies) func retryOfACancelledNameIsRefusedUntilTheCancelSettles() async throws {
    // Otherwise `wt` hands the retry the first run's worktree, which the cancel then deletes.
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    useSandboxBase(sandbox)
    let store = makeStore(
      sandbox: sandbox,
      worktrees: [makeWorktree(at: sandbox.repoURL, branch: "main", sandbox: sandbox)]
    )
    let started = LockIsolated<[String]>([])
    let (stream, continuation) = AsyncThrowingStream.makeStream(of: GitWorktreeCreateEvent.self)
    store.dependencies.gitClient.createWorktreeStream = { name, _, _, _, _, _, _ in
      started.withValue { $0.append(name) }
      return stream
    }
    let repositoryID = RepositoryID(sandbox.repoURL.path(percentEncoded: false))
    let firstID = WorktreeID("\(WorktreeID.pendingPrefix)first")
    let retryID = WorktreeID("\(WorktreeID.pendingPrefix)retry")

    await store.send(
      .createWorktreeInRepository(
        repositoryID: repositoryID, nameSource: .explicit("feature"),
        baseRefSource: .repositorySetting, fetchOrigin: false, pendingID: firstID))
    await store.send(.cancelPendingWorktree(firstID))
    await store.send(
      .createWorktreeInRepository(
        repositoryID: repositoryID, nameSource: .explicit("Feature"),
        baseRefSource: .repositorySetting, fetchOrigin: false, pendingID: retryID))
    continuation.finish(throwing: GitClientError.commandFailed(command: "wt sw", message: "boom"))
    await store.finish(timeout: HangGuard.duration)
    await store.skipReceivedActions()

    #expect(started.value == ["feature"])
    #expect(store.state.cancelledPendingWorktrees.isEmpty)
  }

  // MARK: - Reusing an existing branch.

  /// `existing`, one commit ahead of `main` and tracking it, with no worktree. Returns its tip.
  private func makeUnusedBranch(in sandbox: Sandbox) async throws -> String {
    let repoPath = sandbox.repoURL.path(percentEncoded: false)
    try await Sandbox.git(["-C", repoPath, "switch", "-c", "existing"])
    try await Sandbox.git(["-C", repoPath, "commit", "--allow-empty", "-m", "work"])
    try await Sandbox.git(["-C", repoPath, "switch", "main"])
    try await Sandbox.git(["-C", repoPath, "branch", "--set-upstream-to=main", "existing"])
    return try await Sandbox.git(["-C", repoPath, "rev-parse", "refs/heads/existing"])
  }

  private func expectUntouched(tip: String, in sandbox: Sandbox) async throws {
    let repoPath = sandbox.repoURL.path(percentEncoded: false)
    #expect(try await Sandbox.git(["-C", repoPath, "rev-parse", "refs/heads/existing"]) == tip)
    let upstream = try await Sandbox.git([
      "-C", repoPath, "for-each-ref", "--format=%(upstream)", "refs/heads/existing",
    ])
    #expect(upstream.trimmingCharacters(in: .whitespacesAndNewlines) == "refs/heads/main")
  }

  private func makeReuseStore(_ sandbox: Sandbox) -> TestStoreOf<RepositoriesFeature> {
    makeStore(sandbox: sandbox, worktrees: [makeWorktree(at: sandbox.repoURL, branch: "main", sandbox: sandbox)])
  }

  private func reuseExisting(in sandbox: Sandbox, pendingID: Worktree.ID? = nil) -> RepositoriesFeature.Action {
    .createWorktreeInRepository(
      repositoryID: RepositoryID(sandbox.repoURL.path(percentEncoded: false)),
      nameSource: .explicit("existing"),
      baseRefSource: .explicit("main"),
      upstream: .unset,
      fetchOrigin: false,
      reuseExistingBranch: true,
      pendingID: pendingID
    )
  }

  private func addFailingCheckoutHook(to sandbox: Sandbox) throws {
    let hook = sandbox.repoURL.appending(path: ".git/hooks/post-checkout")
    try FileManager.default.createDirectory(at: hook.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "#!/bin/sh\nexit 1\n".write(to: hook, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: hook.path(percentEncoded: false))
  }

  @Test(.dependencies) func reuseChecksTheBranchOutUnchanged() async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    useSandboxBase(sandbox)
    let tip = try await makeUnusedBranch(in: sandbox)
    let store = makeReuseStore(sandbox)

    await store.send(reuseExisting(in: sandbox))
    await store.receive(\.createRandomWorktreeSucceeded, timeout: HangGuard.duration)
    await store.finish(timeout: HangGuard.duration)

    let created = sandbox.baseDirectory.appending(path: "existing").path(percentEncoded: false)
    let head = try await Sandbox.git(["-C", created, "symbolic-ref", "HEAD"])
    #expect(head.trimmingCharacters(in: .whitespacesAndNewlines) == "refs/heads/existing")
    try await expectUntouched(tip: tip, in: sandbox)
  }

  @Test(.dependencies) func cancelledReuseRemovesTheNewWorktreeAndKeepsTheBranch() async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    useSandboxBase(sandbox)
    let tip = try await makeUnusedBranch(in: sandbox)
    let store = makeReuseStore(sandbox)
    let pendingID = WorktreeID("\(WorktreeID.pendingPrefix)reuse-cancel")
    // Hold the check until the cancel is in, so the creation can't settle first.
    let (cancelled, cancelledContinuation) = AsyncStream.makeStream(of: Void.self)
    let branchAvailability = store.dependencies.gitClient.branchAvailability
    store.dependencies.gitClient.branchAvailability = { branch, root in
      for await _ in cancelled {}
      return try await branchAvailability(branch, root)
    }

    await store.send(reuseExisting(in: sandbox, pendingID: pendingID))
    await store.send(.cancelPendingWorktree(pendingID))
    cancelledContinuation.finish()
    await store.receive(\.createRandomWorktreeSucceeded, timeout: HangGuard.duration)
    await store.finish(timeout: HangGuard.duration)

    let created = sandbox.baseDirectory.appending(path: "existing").path(percentEncoded: false)
    #expect(!FileManager.default.fileExists(atPath: created))
    try await expectUntouched(tip: tip, in: sandbox)
  }

  @Test(.dependencies) func failedReuseKeepsTheBranchAndARetryChangesNothing() async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    useSandboxBase(sandbox)
    let tip = try await makeUnusedBranch(in: sandbox)
    // Git registers the worktree, then `wt` exits non-zero.
    try addFailingCheckoutHook(to: sandbox)
    let store = makeReuseStore(sandbox)

    for _ in 1...2 {
      await store.send(reuseExisting(in: sandbox))
      await store.receive(\.createRandomWorktreeFailed, timeout: HangGuard.duration)
      await store.finish(timeout: HangGuard.duration)
      // The retry is refused before git runs, so nothing follows its failure.
      await store.skipReceivedActions(strict: false)
    }

    // Each failed creation has its own message.
    #expect(store.state.messages.last?.detail?.contains("already checked out") == true)
    let created = sandbox.baseDirectory.appending(path: "existing").path(percentEncoded: false)
    #expect(FileManager.default.fileExists(atPath: created))
    try await expectUntouched(tip: tip, in: sandbox)
  }

  @Test(.dependencies, arguments: [true, false])
  func reuseRefusesAFolderThatAlreadyExists(isEmpty: Bool) async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    useSandboxBase(sandbox)
    let tip = try await makeUnusedBranch(in: sandbox)
    let folder = sandbox.baseDirectory.appending(path: "existing", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    if !isEmpty {
      try "precious".write(to: folder.appending(path: "keep.txt"), atomically: true, encoding: .utf8)
    }
    let store = makeReuseStore(sandbox)

    await store.send(reuseExisting(in: sandbox))
    await store.receive(\.createRandomWorktreeFailed, timeout: HangGuard.duration)
    await store.finish(timeout: HangGuard.duration)

    #expect(store.state.messages.first?.detail?.contains("already exists") == true)
    let contents = try FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))
    #expect(contents == (isEmpty ? [] : ["keep.txt"]))
    try await expectUntouched(tip: tip, in: sandbox)
  }

  /// Somebody else takes the branch between the check and `wt`, which then succeeds with their worktree.
  @Test(.dependencies, arguments: [true, false], ["kept by hand \n", nil])
  func aBranchTakenAfterTheCheckKeepsTheOtherWorktree(isCancelled: Bool, lockReason: String?) async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    useSandboxBase(sandbox)
    let tip = try await makeUnusedBranch(in: sandbox)
    let other = sandbox.root.appending(path: "other", directoryHint: .isDirectory)
    let uncommitted = other.appending(path: "uncommitted.txt")
    let store = makeReuseStore(sandbox)
    let pendingID = WorktreeID("\(WorktreeID.pendingPrefix)reuse-race")
    let (ready, readyContinuation) = AsyncStream.makeStream(of: Void.self)
    let repoPath = sandbox.repoURL.path(percentEncoded: false)
    let lock = sandbox.repoURL.appending(path: ".git/worktrees/other/locked")
    // Every reload locks unlocked worktrees; leave only the creation's own writes.
    store.dependencies.gitClient.reconcileSupacodeLocks = { _ in }
    store.dependencies.gitClient.isBareRepository = { _ in
      for await _ in ready {}
      try await Sandbox.git(["-C", repoPath, "worktree", "add", other.path(percentEncoded: false), "existing"])
      try "precious".write(to: uncommitted, atomically: true, encoding: .utf8)
      try lockReason?.write(to: lock, atomically: true, encoding: .utf8)
      return false
    }

    await store.send(reuseExisting(in: sandbox, pendingID: pendingID))
    if isCancelled {
      await store.send(.cancelPendingWorktree(pendingID))
    }
    readyContinuation.finish()
    await store.receive(\.createRandomWorktreeFailed, timeout: HangGuard.duration)
    await store.finish(timeout: HangGuard.duration)

    #expect(store.state.messages.first?.detail?.contains("already checked out") == (isCancelled ? nil : true))
    #expect(FileManager.default.fileExists(atPath: uncommitted.path(percentEncoded: false)))
    #expect((try? Data(contentsOf: lock)) == lockReason.map { Data($0.utf8) })
    try await expectUntouched(tip: tip, in: sandbox)
  }

  @Test(.dependencies) func aBranchDeletedAfterTheCheckIsNotCreatedAgain() async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    useSandboxBase(sandbox)
    _ = try await makeUnusedBranch(in: sandbox)
    let store = makeReuseStore(sandbox)
    let repoPath = sandbox.repoURL.path(percentEncoded: false)
    store.dependencies.gitClient.isBareRepository = { _ in
      try await Sandbox.git(["-C", repoPath, "branch", "-D", "existing"])
      return false
    }

    await store.send(reuseExisting(in: sandbox))
    await store.receive(\.createRandomWorktreeFailed, timeout: HangGuard.duration)
    await store.finish(timeout: HangGuard.duration)

    #expect(try await !branchExists("existing", in: sandbox))
  }

  /// What a remote creation runs, with positional arguments behind `--`.
  @Test(.dependencies) func gitTakesTheRemoteCreationArguments() async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    let client = GitClient()
    let folder = sandbox.root.appending(path: "added", directoryHint: .isDirectory)

    try await client.createGitWorktree(in: sandbox.repoURL, name: "added", baseRef: "main", worktreePath: folder)
    #expect(FileManager.default.fileExists(atPath: folder.path(percentEncoded: false)))
    let upstream = ["-C", sandbox.repoURL.path(percentEncoded: false), "for-each-ref", "--format=%(upstream)"]
    try await client.setUpstreamBranch("added", to: "main", for: sandbox.repoURL)
    #expect(try await Sandbox.git(upstream + ["refs/heads/added"]).contains("refs/heads/main"))
    try await client.unsetUpstreamBranch("added", for: sandbox.repoURL)
    #expect(try await !Sandbox.git(upstream + ["refs/heads/added"]).contains("main"))
  }

  @Test(.dependencies) func branchAvailabilityClassifiesRealBranches() async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    let repoPath = sandbox.repoURL.path(percentEncoded: false)
    let busy = sandbox.root.appending(path: "busy").path(percentEncoded: false)
    try await Sandbox.git(["-C", repoPath, "branch", "unused/nested"])
    try await Sandbox.git(["-C", repoPath, "worktree", "add", "-b", "busy", busy])
    let client = GitClient()

    #expect(try await client.branchAvailability("unused/nested", for: sandbox.repoURL) == .reusable)
    #expect(try await client.branchAvailability("unused", for: sandbox.repoURL) == .absent)
    #expect(try await client.branchAvailability("missing", for: sandbox.repoURL) == .absent)
    try await expectCheckout("busy", in: sandbox.repoURL, at: "/busy", client: client)
    try await expectCheckout("main", in: sandbox.repoURL, at: "/repo", client: client)

    // A bare repository's HEAD names a branch without checking it out.
    let bare = sandbox.root.appending(path: "bare.git")
    let barePath = bare.path(percentEncoded: false)
    try await Sandbox.git(["clone", "--bare", repoPath, barePath])
    #expect(try await client.branchAvailability("main", for: bare) == .reusable)
    let linked = sandbox.root.appending(path: "linked").path(percentEncoded: false)
    try await Sandbox.git(["-C", barePath, "worktree", "add", linked, "main"])
    try await expectCheckout("main", in: bare, at: "/linked", client: client)
  }

  private func expectCheckout(_ branch: String, in root: URL, at suffix: String, client: GitClient) async throws {
    guard case .checkedOut(let path) = try await client.branchAvailability(branch, for: root) else {
      Issue.record("Expected \(branch) to be checked out")
      return
    }
    #expect(URL(filePath: path).path(percentEncoded: false).contains(suffix))
  }
}
