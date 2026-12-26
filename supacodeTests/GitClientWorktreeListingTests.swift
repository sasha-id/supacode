import ConcurrencyExtras
import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

/// Worktree ids key saved layouts, pins and titles, and `wt` still creates
/// worktrees and finds repository roots. So the listing read straight from git
/// must name every worktree exactly as `wt ls` does, in any repository shape.
struct GitClientWorktreeListingTests {
  enum Shape: CaseIterable {
    case ordinary, odd, broken, submodule, separateGitDirectory, bare, nestedBare, movedBehindSymlink, recased
  }

  @Test(arguments: Shape.allCases)
  func listingMatchesWt(shape: Shape) async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let repository = try await fixture.build(shape)

    for root in repository.roots {
      let processCount = LockIsolated(0)
      let shell = ShellClient(
        run: { executable, arguments, directory in
          processCount.withValue { $0 += 1 }
          return try await ShellClient.live.run(executable, arguments, directory)
        },
        runLoginImpl: { _, _, _, _ in throw CancellationError() }
      )
      let listed = try await GitClient(shell: shell).worktrees(for: root)
      let expected = try await Self.worktreesFromWt(root)

      #expect(listed == expected)
      // `==` treats composed and decomposed unicode as equal, stored bytes do not.
      #expect(listed.map { Array($0.id.rawValue.utf8) } == expected.map { Array($0.id.rawValue.utf8) })
      #expect(listed.count == repository.worktreeCount)
      #expect(processCount.value == 1 + repository.extraProcesses)
    }
  }

  @Test func failedLookupFailsTheListingInsteadOfChangingAnID() async throws {
    let fixture = try Fixture()
    defer { fixture.cleanup() }
    let root = try #require(try await fixture.build(.submodule).roots.first)
    let shell = ShellClient(
      run: { executable, arguments, directory in
        guard !arguments.contains("rev-parse") else { throw CancellationError() }
        return try await ShellClient.live.run(executable, arguments, directory)
      },
      runLoginImpl: { _, _, _, _ in throw CancellationError() }
    )

    await #expect(throws: CancellationError.self) {
      _ = try await GitClient(shell: shell).worktrees(for: root)
    }
  }

  /// The listing as the app built it from the bundled `wt ls --json`.
  private static func worktreesFromWt(_ root: URL) async throws -> [Worktree] {
    let script = try #require(Bundle.main.url(forResource: "wt", withExtension: nil, subdirectory: "git-wt"))
    let json = try await ShellClient.live.run(script, ["ls", "--json"], root).stdout
    let root = root.standardizedFileURL
    let worktrees = try JSONDecoder().decode([GitWtWorktreeEntry].self, from: Data(json.utf8))
      .filter { !$0.isBare }
      .map { entry in
        let url = GitClient.listedWorktreeURL(path: entry.path)
        let dates = try? url.resourceValues(forKeys: [.creationDateKey])
        return Worktree(
          location: .local(workingDirectory: url, repositoryRoot: root),
          kind: .git,
          name: entry.branch.isEmpty ? url.lastPathComponent : entry.branch,
          detail: detail(from: root, to: url),
          createdAt: dates?.creationDate,
          isMissing: !FileManager.default.fileExists(atPath: entry.path),
          isAttached: !entry.branch.isEmpty
        )
      }
    // Newest first, ties in listing order.
    return worktrees.enumerated().sorted { lhs, rhs in
      let (left, right) = (lhs.element.createdAt ?? .distantPast, rhs.element.createdAt ?? .distantPast)
      return left == right ? lhs.offset < rhs.offset : left > right
    }.map(\.element)
  }

  private static func detail(from root: URL, to url: URL) -> String {
    let (base, target) = (root.pathComponents, url.standardizedFileURL.pathComponents)
    let shared = zip(base, target).prefix { $0 == $1 }.count
    let steps = Array(repeating: "..", count: base.count - shared) + target.dropFirst(shared)
    return steps.isEmpty ? "." : steps.joined(separator: "/")
  }
}

private struct Fixture {
  /// Below `/tmp`, itself a symlink to `/private/tmp`.
  let container = URL(filePath: "/tmp/supacode-listing-\(UUID().uuidString)", directoryHint: .isDirectory)

  init() throws {
    try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
  }

  func cleanup() {
    try? FileManager.default.removeItem(at: container)
  }

  struct Repository {
    /// Directories the repository can be listed from.
    let roots: [URL]
    let worktreeCount: Int
    /// One per directory that is listed without a `.git` of its own.
    var extraProcesses = 0
  }

  func build(_ shape: GitClientWorktreeListingTests.Shape) async throws -> Repository {
    switch shape {
    case .ordinary:
      try await makeRepository("repo")
      try await git("repo", "worktree", "add", path("repo/.worktrees/feature/nested"), "-b", "feature/nested")
      try await git("repo", "worktree", "add", path("outside"), "-b", "outside")
      try await git("repo", "worktree", "add", "--detach", path("detached"))
      try await git("repo", "worktree", "add", path("locked"), "-b", "locked")
      try await git("repo", "worktree", "lock", "--reason", "a\n\nworktree /x", path("locked"))
      for name in ["prunable", "gone/parent"] {
        try await git("repo", "worktree", "add", path(name), "-b", name)
      }
      try remove("prunable")
      try remove("gone")
      return Repository(roots: [url("repo"), url("repo/.worktrees/feature/nested"), url("detached")], worktreeCount: 7)

    case .odd:
      try await makeRepository("Main Dir")
      let decomposed = "decomposed-e\u{301}"
      try FileManager.default.createDirectory(atPath: path(decomposed), withIntermediateDirectories: true)
      let names = ["composed-\u{e9}", decomposed, "trailing space ", " leading", "🚀 \"quoted\""]
      for (index, name) in names.enumerated() {
        try await git("Main Dir", "worktree", "add", path(name), "-b", "odd-\(index)")
      }
      // Registered with the letter case that was typed, not the one on disk.
      try await git("Main Dir", "worktree", "add", path("main dir/Linked"), "-b", "odd-case")
      return Repository(roots: [url("Main Dir"), url("main dir")], worktreeCount: names.count + 2)

    case .broken:
      try await makeRepository("repo")
      try await git("repo", "worktree", "add", path("repo/.worktrees/inside"), "-b", "inside")
      try await git("repo", "worktree", "add", path("outside"), "-b", "outside")
      try remove("repo/.worktrees/inside/.git")
      try remove("outside/.git")
      return Repository(roots: [url("repo")], worktreeCount: 3, extraProcesses: 2)

    case .submodule:
      try await makeRepository("library")
      try await makeRepository("super")
      _ = try await GitWtWorktreeEntryTests.run(
        "/usr/bin/git",
        ["-C", path("super"), "-c", "protocol.file.allow=always", "submodule", "add", path("library"), "module"]
      )
      try await git("super/module", "worktree", "add", path("module-feature"), "-b", "module-feature")
      return Repository(roots: [url("super/module"), url("module-feature")], worktreeCount: 2, extraProcesses: 1)

    case .separateGitDirectory:
      try await git(".", "init", "--separate-git-dir", path("storage"), path("repo"))
      try await git("repo", "commit", "--allow-empty", "-m", "init")
      try await git("repo", "worktree", "add", path("feature"), "-b", "feature")
      return Repository(roots: [url("repo"), url("feature")], worktreeCount: 2, extraProcesses: 1)

    case .bare:
      try await makeRepository("source")
      try await git(".", "clone", "--bare", path("source"), path("repo.git"))
      try await git("repo.git", "worktree", "add", path("feature"), "-b", "feature")
      return Repository(roots: [url("repo.git"), url("feature")], worktreeCount: 1)

    case .nestedBare:
      try await makeRepository("source")
      try await git(".", "clone", "--bare", path("source"), path("repo/.bare"))
      try "gitdir: ./.bare".write(to: url("repo").appending(path: ".git"), atomically: true, encoding: .utf8)
      try await git("repo", "worktree", "add", path("repo/feature"), "-b", "feature")
      return Repository(roots: [url("repo"), url("repo/feature")], worktreeCount: 1)

    case .movedBehindSymlink:
      try await makeRepository("repo")
      for name in ["repo/.worktrees/feature", "repo/.worktrees/gone"] {
        try await git("repo", "worktree", "add", path(name), "-b", name)
      }
      try remove("repo/.worktrees/gone")
      try FileManager.default.moveItem(atPath: path("repo"), toPath: path("moved"))
      try FileManager.default.createSymbolicLink(atPath: path("repo"), withDestinationPath: path("moved"))
      return Repository(roots: [url("repo"), url("moved")], worktreeCount: 3)

    case .recased:
      try await makeRepository("Repo")
      try await git("Repo", "worktree", "add", path("Repo/.worktrees/feature"), "-b", "feature")
      try FileManager.default.moveItem(atPath: path("Repo"), toPath: path("intermediate"))
      try FileManager.default.moveItem(atPath: path("intermediate"), toPath: path("repo"))
      return Repository(roots: [url("Repo"), url("repo")], worktreeCount: 2)
    }
  }

  private func path(_ name: String) -> String {
    container.path(percentEncoded: false) + name
  }

  private func url(_ name: String) -> URL {
    URL(filePath: path(name), directoryHint: .isDirectory)
  }

  private func remove(_ name: String) throws {
    try FileManager.default.removeItem(atPath: path(name))
  }

  private func makeRepository(_ name: String) async throws {
    try await git(".", "init", path(name))
    try await git(name, "commit", "--allow-empty", "-m", "init")
  }

  private func git(_ directory: String, _ arguments: String...) async throws {
    try await GitWtWorktreeEntryTests.run("/usr/bin/git", ["-C", path(directory)] + arguments)
  }
}
