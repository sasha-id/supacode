import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

struct GitClientRemoveWorktreeTests {
  /// A lock that survives `removeWorktree`'s release (e.g. a concurrent backfill
  /// re-locking mid-relocation) makes prune skip the entry, so the forced
  /// `git worktree remove` is the only cleanup. Once the directory is relocated,
  /// git rejects a trailing-slash path as "not a working tree", leaving the
  /// entry behind as a missing sidebar row.
  @Test func removeWorktreeDropsLockedEntryAfterRelocation() async throws {
    let tempRoot = URL(filePath: "/tmp", directoryHint: .isDirectory)
      .appending(path: "wt-remove-\(UUID().uuidString)", directoryHint: .isDirectory)
    let repoURL = tempRoot.appending(path: "repo", directoryHint: .isDirectory)
    let worktreeURL = tempRoot.appending(path: "wt", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: repoURL, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let repoPath = repoURL.path(percentEncoded: false)
    try Self.git(["init", "-q", repoPath])
    try Self.git([
      "-C", repoPath, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty",
      "-m", "i",
    ])
    try Self.git([
      "-C", repoPath, "worktree", "add", "-q", "-b", "wt", worktreeURL.path(percentEncoded: false),
    ])
    try Self.git([
      "-C", repoPath, "worktree", "lock", "--reason", "held",
      worktreeURL.path(percentEncoded: false),
    ])

    let worktree = Worktree(
      id: WorktreeID(worktreeURL.path(percentEncoded: false)),
      name: "wt",
      detail: "",
      workingDirectory: worktreeURL,
      repositoryRootURL: repoURL
    )
    #expect(worktree.workingDirectory.path(percentEncoded: false).hasSuffix("/"))

    _ = try await GitClient(shell: .liveValue).removeWorktree(worktree, deleteBranch: false)

    let listing = try Self.git(["-C", repoPath, "worktree", "list", "--porcelain"])
    // Only the main worktree remains.
    #expect(listing.split(separator: "\n").filter { $0.hasPrefix("worktree ") }.count == 1)
  }

  /// Relocating across volumes makes `FileManager.moveItem` fall back to a full
  /// recursive copy, so a delete of a large worktree stalls before git runs. The
  /// worktree here sits on the test source's volume, which differs from `/tmp`
  /// when sources live on a separate APFS volume.
  @Test func relocateWorktreeDirectoryStaysOnTheWorktreeVolume() throws {
    let fileManager = FileManager.default
    let sourceDirectory = URL(filePath: #filePath).deletingLastPathComponent()
    let scratch = try fileManager.url(
      for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: sourceDirectory, create: true)
    defer { try? fileManager.removeItem(at: scratch) }
    let worktreeURL = scratch.appending(path: "wt", directoryHint: .isDirectory)
    try fileManager.createDirectory(at: worktreeURL, withIntermediateDirectories: true)
    try Data("x".utf8).write(to: worktreeURL.appending(path: "file"))

    let relocated = try #require(GitClient.relocateWorktreeDirectory(worktreeURL))
    defer { try? fileManager.removeItem(at: relocated) }

    #expect(!fileManager.fileExists(atPath: worktreeURL.path(percentEncoded: false)))
    #expect(try Self.volume(of: relocated) == Self.volume(of: scratch))
    let relocatedFile = relocated.appending(path: "wt").appending(path: "file")
    #expect(try Data(contentsOf: relocatedFile) == Data("x".utf8))
  }

  /// The directory URL ends in "/", which rename(2) takes as "follow the link".
  @Test func relocateWorktreeDirectoryMovesOnlyASymlinkItself() throws {
    let fileManager = FileManager.default
    let scratch = fileManager.temporaryDirectory
      .appending(path: "wt-link-\(UUID().uuidString)", directoryHint: .isDirectory)
    let targetURL = scratch.appending(path: "target", directoryHint: .isDirectory)
    try fileManager.createDirectory(at: targetURL, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: scratch) }
    try fileManager.createSymbolicLink(
      atPath: scratch.appending(path: "wt").path(percentEncoded: false),
      withDestinationPath: targetURL.path(percentEncoded: false))

    let relocated = try #require(
      GitClient.relocateWorktreeDirectory(scratch.appending(path: "wt", directoryHint: .isDirectory)))
    defer { try? fileManager.removeItem(at: relocated) }

    #expect(fileManager.fileExists(atPath: targetURL.path(percentEncoded: false)))
  }

  /// A worktree moved elsewhere with a symlink left at its old path: git resolves
  /// the link to the moved worktree, so the delete must refuse and touch nothing.
  @Test func removeWorktreeRefusesASymlinkedDirectory() async throws {
    let fileManager = FileManager.default
    let scratch = fileManager.temporaryDirectory
      .appending(path: "wt-link-\(UUID().uuidString)", directoryHint: .isDirectory)
    let repoURL = scratch.appending(path: "repo", directoryHint: .isDirectory)
    let movedURL = scratch.appending(path: "moved", directoryHint: .isDirectory)
    let linkURL = scratch.appending(path: "wt", directoryHint: .isDirectory)
    try fileManager.createDirectory(at: repoURL, withIntermediateDirectories: true)
    defer { try? fileManager.removeItem(at: scratch) }
    let repoPath = repoURL.path(percentEncoded: false)
    let movedPath = movedURL.path(percentEncoded: false)
    try Self.git(["init", "-q", repoPath])
    try Self.git([
      "-C", repoPath, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty",
      "-m", "i",
    ])
    try Self.git(["-C", repoPath, "worktree", "add", "-q", "-b", "wt", movedPath])
    GitClient.writeSupacodeLock(at: repoURL.appending(path: ".git/worktrees/moved"))
    let sentinelURL = movedURL.appending(path: "file")
    try Data("x".utf8).write(to: sentinelURL)
    try fileManager.createSymbolicLink(
      atPath: scratch.appending(path: "wt").path(percentEncoded: false), withDestinationPath: movedPath)

    let worktree = Worktree(
      id: WorktreeID(linkURL.path(percentEncoded: false)),
      name: "wt",
      detail: "",
      workingDirectory: linkURL,
      repositoryRootURL: repoURL
    )
    await #expect(throws: GitClientError.self) {
      _ = try await GitClient(shell: .liveValue).removeWorktree(worktree, deleteBranch: true)
    }

    #expect(try Data(contentsOf: sentinelURL) == Data("x".utf8))
    let entries = try Self.git(["-C", repoPath, "worktree", "list", "--porcelain"])
    #expect(entries.contains("branch refs/heads/wt\n"))
    #expect(entries.contains("\nlocked"))
  }

  /// A detached worktree is named after its folder, so a local branch with the
  /// same name is unrelated and must survive the delete.
  @Test func removeWorktreeKeepsABranchNamedLikeADetachedWorktree() async throws {
    let scratch = FileManager.default.temporaryDirectory
      .appending(path: "wt-detached-\(UUID().uuidString)", directoryHint: .isDirectory)
    let repoURL = scratch.appending(path: "repo", directoryHint: .isDirectory)
    let worktreeURL = scratch.appending(path: "wt", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: repoURL, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let repoPath = repoURL.path(percentEncoded: false)
    let worktreePath = worktreeURL.path(percentEncoded: false)
    let commit = [
      "-C", repoPath, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m",
    ]
    try Self.git(["init", "-q", "-b", "main", repoPath])
    try Self.git(commit + ["i"])
    try Self.git(["-C", repoPath, "checkout", "-q", "-b", "wt"])
    try Self.git(commit + ["only on wt"])
    let branchTip = try Self.git(["-C", repoPath, "rev-parse", "refs/heads/wt"])
    try Self.git(["-C", repoPath, "checkout", "-q", "main"])
    try Self.git(["-C", repoPath, "worktree", "add", "-q", "--detach", worktreePath])

    let client = GitClient(shell: .liveValue)
    let worktree = try #require(try await client.worktrees(for: repoURL).first { $0.name == "wt" })
    #expect(!worktree.isAttached)
    _ = try await client.removeWorktree(worktree, deleteBranch: true)

    #expect(!FileManager.default.fileExists(atPath: worktreePath))
    #expect(try Self.git(["-C", repoPath, "for-each-ref", "--format=%(objectname)", "refs/heads/wt"]) == branchTip)
  }

  /// The app can still show the old name when an agent has just switched branches.
  @Test(arguments: ["wt", "spike"])
  func removeWorktreeDeletesOnlyTheBranchCheckedOutThere(checkedOut: String) async throws {
    let scratch = FileManager.default.temporaryDirectory
      .appending(path: "wt-switched-\(UUID().uuidString)", directoryHint: .isDirectory)
    let repoURL = scratch.appending(path: "repo", directoryHint: .isDirectory)
    let worktreeURL = scratch.appending(path: "wt", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: repoURL, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: scratch) }
    let repoPath = repoURL.path(percentEncoded: false)
    let worktreePath = worktreeURL.path(percentEncoded: false)
    try Self.git(["init", "-q", "-b", "main", repoPath])
    try Self.git([
      "-C", repoPath, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty", "-m", "i",
    ])
    try Self.git(["-C", repoPath, "branch", "spike"])
    try Self.git(["-C", repoPath, "worktree", "add", "-q", "-b", "wt", worktreePath])
    try Self.git(["-C", worktreePath, "checkout", "-q", checkedOut])

    let worktree = Worktree(
      id: WorktreeID(worktreePath), name: "wt", detail: "", workingDirectory: worktreeURL,
      repositoryRootURL: repoURL)
    _ = try await GitClient(shell: .liveValue).removeWorktree(worktree, deleteBranch: true)

    #expect(!FileManager.default.fileExists(atPath: worktreePath))
    let branches = try Self.git(["-C", repoPath, "for-each-ref", "--format=%(refname:short)", "refs/heads"])
      .split(separator: "\n")
    #expect(branches == (checkedOut == "wt" ? ["main", "spike"] : ["main", "spike", "wt"]))
  }

  /// With the directory neither relocated nor removed by git, the delete failed
  /// and must say so instead of dropping the sidebar row.
  @Test func removeWorktreeThrowsWhenTheDirectoryStaysInPlace() async throws {
    let fileManager = FileManager.default
    let scratch = fileManager.temporaryDirectory
      .appending(path: "wt-stuck-\(UUID().uuidString)", directoryHint: .isDirectory)
    let repoURL = scratch.appending(path: "repo", directoryHint: .isDirectory)
    let parentURL = scratch.appending(path: "parent", directoryHint: .isDirectory)
    let worktreeURL = parentURL.appending(path: "wt", directoryHint: .isDirectory)
    try fileManager.createDirectory(at: repoURL, withIntermediateDirectories: true)
    try fileManager.createDirectory(at: parentURL, withIntermediateDirectories: true)
    let parentPath = parentURL.path(percentEncoded: false)
    defer {
      try? fileManager.setAttributes([.posixPermissions: 0o755], ofItemAtPath: parentPath)
      try? fileManager.removeItem(at: scratch)
    }
    let repoPath = repoURL.path(percentEncoded: false)
    try Self.git(["init", "-q", repoPath])
    try Self.git([
      "-C", repoPath, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-q", "--allow-empty",
      "-m", "i",
    ])
    try Self.git([
      "-C", repoPath, "worktree", "add", "-q", "-b", "wt", worktreeURL.path(percentEncoded: false),
    ])
    try fileManager.setAttributes([.posixPermissions: 0o555], ofItemAtPath: parentPath)

    let worktree = Worktree(
      id: WorktreeID(worktreeURL.path(percentEncoded: false)),
      name: "wt",
      detail: "",
      workingDirectory: worktreeURL,
      repositoryRootURL: repoURL
    )
    await #expect(throws: (any Error).self) {
      _ = try await GitClient(shell: .liveValue).removeWorktree(worktree, deleteBranch: true)
    }
    #expect(fileManager.fileExists(atPath: worktreeURL.path(percentEncoded: false)))
  }

  private static func volume(of url: URL) throws -> Int {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))
    return try #require(attributes[.systemNumber] as? Int)
  }

  @discardableResult
  private static func git(_ arguments: [String]) throws -> String {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/git")
    process.arguments = arguments
    let pipe = Pipe()
    process.standardOutput = pipe
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    try #require(process.terminationStatus == 0)
    return try #require(String(bytes: data, encoding: .utf8))
  }
}
