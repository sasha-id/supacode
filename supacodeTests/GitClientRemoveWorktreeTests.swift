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
