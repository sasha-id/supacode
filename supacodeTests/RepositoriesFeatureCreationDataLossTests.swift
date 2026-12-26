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
    await store.receive(\.createRandomWorktreeFailed, timeout: .seconds(60))
    await store.finish(timeout: .seconds(60))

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
    await store.receive(\.createRandomWorktreeFailed, timeout: .seconds(60))
    await store.finish(timeout: .seconds(60))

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

  @Test(.dependencies) func successfulCreationIsKept() async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    useSandboxBase(sandbox)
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
    await store.receive(\.createRandomWorktreeSucceeded, timeout: .seconds(60))
    await store.finish(timeout: .seconds(60))

    let created = sandbox.baseDirectory.appending(path: "feature/.git")
    #expect(FileManager.default.fileExists(atPath: created.path(percentEncoded: false)))
    #expect(try await branchExists("feature", in: sandbox))
  }

  @Test(.dependencies) func cancelledCreationIsRemoved() async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    useSandboxBase(sandbox)
    let store = makeStore(
      sandbox: sandbox,
      worktrees: [makeWorktree(at: sandbox.repoURL, branch: "main", sandbox: sandbox)]
    )
    let pendingID = WorktreeID("\(WorktreeID.pendingPrefix)creation-cancel")

    await store.send(
      .createWorktreeInRepository(
        repositoryID: RepositoryID(sandbox.repoURL.path(percentEncoded: false)),
        nameSource: .explicit("feature"),
        baseRefSource: .repositorySetting,
        fetchOrigin: false,
        pendingID: pendingID
      )
    )
    await store.send(.cancelPendingWorktree(pendingID))
    await store.receive(\.createRandomWorktreeSucceeded, timeout: .seconds(60))
    await store.finish(timeout: .seconds(60))

    let created = sandbox.baseDirectory.appending(path: "feature", directoryHint: .isDirectory)
    #expect(!FileManager.default.fileExists(atPath: created.path(percentEncoded: false)))
    #expect(try await !branchExists("feature", in: sandbox))
  }

  @Test(.dependencies) func failureAfterWorktreeAddIsCleanedUp() async throws {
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
    await store.receive(\.createRandomWorktreeFailed, timeout: .seconds(60))
    await store.finish(timeout: .seconds(60))

    let created = sandbox.baseDirectory.appending(path: "feature", directoryHint: .isDirectory)
    #expect(!FileManager.default.fileExists(atPath: created.path(percentEncoded: false)))
    #expect(try await !branchExists("feature", in: sandbox))
  }

  @Test(.dependencies) func failureOnOccupiedFolderKeepsItAndDropsTheStrayBranch() async throws {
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
    await store.receive(\.createRandomWorktreeFailed, timeout: .seconds(60))
    await store.finish(timeout: .seconds(60))

    #expect(FileManager.default.fileExists(atPath: keep.path(percentEncoded: false)))
    #expect(try await !branchExists("feature", in: sandbox))
  }

  @Test(.dependencies) func strayBranchCleanupKeepsABranchThatMoved() async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    let repoPath = sandbox.repoURL.path(percentEncoded: false)
    try await Sandbox.git(["-C", repoPath, "checkout", "-b", "advanced"])
    try await Sandbox.git(["-C", repoPath, "commit", "--allow-empty", "-m", "work"])
    try await Sandbox.git(["-C", repoPath, "checkout", "main"])

    await #expect(throws: (any Error).self) {
      try await GitClient().deleteBranch("advanced", ifAt: "main", for: sandbox.repoURL)
    }
    #expect(try await branchExists("advanced", in: sandbox))
  }

  @Test(.dependencies) func cancelKeepsAnExistingWorktreeHandedBackByWt() async throws {
    let sandbox = try await Sandbox()
    defer { sandbox.cleanup() }
    useSandboxBase(sandbox)
    // A tag of the same name hides the branch from the name check, so `wt` returns its worktree.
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
    await store.receive(\.createRandomWorktreeSucceeded, timeout: .seconds(60))
    await store.finish(timeout: .seconds(60))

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
    await store.finish(timeout: .seconds(60))

    #expect(started.value == ["feature"])
    #expect(store.state.cancelRequestedPendingIDs.isEmpty)
  }
}
