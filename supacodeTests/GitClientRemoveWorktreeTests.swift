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
