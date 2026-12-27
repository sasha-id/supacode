import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

nonisolated final class GitWorktreeDiscoveryRecorder: @unchecked Sendable {
  struct Invocation: Equatable {
    let executablePath: String
    let arguments: [String]
    let currentDirectoryPath: String?
  }

  private let lock = NSLock()
  private var runInvocationsValue: [Invocation] = []
  private var loginInvocationsValue: [Invocation] = []

  func recordRun(executableURL: URL, arguments: [String], currentDirectoryURL: URL?) {
    lock.lock()
    runInvocationsValue.append(
      Invocation(
        executablePath: executableURL.path(percentEncoded: false),
        arguments: arguments,
        currentDirectoryPath: currentDirectoryURL?.path(percentEncoded: false)
      )
    )
    lock.unlock()
  }

  func recordLogin(executableURL: URL, arguments: [String], currentDirectoryURL: URL?) {
    lock.lock()
    loginInvocationsValue.append(
      Invocation(
        executablePath: executableURL.path(percentEncoded: false),
        arguments: arguments,
        currentDirectoryPath: currentDirectoryURL?.path(percentEncoded: false)
      )
    )
    lock.unlock()
  }

  func runInvocations() -> [Invocation] {
    lock.lock()
    let value = runInvocationsValue
    lock.unlock()
    return value
  }

  func loginInvocations() -> [Invocation] {
    lock.lock()
    let value = loginInvocationsValue
    lock.unlock()
    return value
  }
}

struct GitClientWorktreeDiscoveryTests {
  @Test func repoRootUsesDirectBundledWtExecution() async throws {
    let recorder = GitWorktreeDiscoveryRecorder()
    let shell = ShellClient(
      run: { executableURL, arguments, currentDirectoryURL in
        recorder.recordRun(
          executableURL: executableURL,
          arguments: arguments,
          currentDirectoryURL: currentDirectoryURL
        )
        return ShellOutput(stdout: "/tmp/repo\n", stderr: "", exitCode: 0)
      },
      runLoginImpl: { executableURL, arguments, currentDirectoryURL, _ in
        recorder.recordLogin(
          executableURL: executableURL,
          arguments: arguments,
          currentDirectoryURL: currentDirectoryURL
        )
        Issue.record("repoRoot should not use runLogin when direct execution succeeds")
        return ShellOutput(stdout: "", stderr: "", exitCode: 0)
      }
    )
    let client = GitClient(shell: shell)
    let worktreeURL = URL(fileURLWithPath: "/tmp/repo/worktree")

    let root = try await client.repoRoot(for: worktreeURL)

    #expect(root.standardizedFileURL.path(percentEncoded: false).hasSuffix("/tmp/repo"))
    let runs = recorder.runInvocations()
    #expect(runs.count == 1)
    if let invocation = runs.first {
      #expect(invocation.arguments == ["root"])
      let normalizedPath = URL(fileURLWithPath: invocation.currentDirectoryPath ?? "")
        .standardizedFileURL
        .path(percentEncoded: false)
        .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
      #expect(normalizedPath == "tmp/repo")
    } else {
      Issue.record("Expected one direct bundled wt invocation for repoRoot")
    }
    #expect(recorder.loginInvocations().isEmpty)
  }

  @Test func worktreesUseOneDirectGitProcess() async throws {
    let recorder = GitWorktreeDiscoveryRecorder()
    let output = """
      worktree /tmp/repo
      HEAD abc
      branch refs/heads/main

      worktree /tmp/repo/.worktrees/feature
      HEAD def
      branch refs/heads/feature
      """
    let shell = ShellClient(
      run: { executableURL, arguments, currentDirectoryURL in
        recorder.recordRun(
          executableURL: executableURL,
          arguments: arguments,
          currentDirectoryURL: currentDirectoryURL
        )
        return ShellOutput(stdout: output, stderr: "", exitCode: 0)
      },
      runLoginImpl: { executableURL, arguments, currentDirectoryURL, _ in
        recorder.recordLogin(
          executableURL: executableURL,
          arguments: arguments,
          currentDirectoryURL: currentDirectoryURL
        )
        Issue.record("worktrees should not use runLogin when direct execution succeeds")
        return ShellOutput(stdout: "", stderr: "", exitCode: 0)
      }
    )
    let client = GitClient(shell: shell)
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")

    let worktrees = try await client.worktrees(for: repoRoot)

    #expect(worktrees.map(\.id) == ["/tmp/repo/", "/tmp/repo/.worktrees/feature/"])
    let runs = recorder.runInvocations()
    #expect(runs.count == 1)
    if let invocation = runs.first {
      #expect(invocation.arguments == ["git", "-C", "/tmp/repo", "worktree", "list", "--porcelain"])
    } else {
      Issue.record("Expected one direct git invocation for worktree discovery")
    }
    #expect(recorder.loginInvocations().isEmpty)
  }

  @Test func worktreesFlagMissingWorkingDirectoryAsOrphan() async throws {
    let tempRoot = URL(filePath: "/tmp", directoryHint: .isDirectory)
      .appending(path: "wt-missing-\(UUID().uuidString)", directoryHint: .isDirectory)
    let repoURL = tempRoot.appending(path: "repo", directoryHint: .isDirectory)
    let liveURL =
      tempRoot
      .appending(path: "repo", directoryHint: .isDirectory)
      .appending(path: ".worktrees", directoryHint: .isDirectory)
      .appending(path: "live", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: liveURL, withIntermediateDirectories: true)
    for url in [repoURL, liveURL] {
      try "gitdir: elsewhere".write(to: url.appending(path: ".git"), atomically: true, encoding: .utf8)
    }
    defer { try? FileManager.default.removeItem(at: tempRoot) }

    let repoPath = repoURL.path(percentEncoded: false)
    let livePath = liveURL.path(percentEncoded: false)
    let missingPath = tempRoot.appending(path: "vanished", directoryHint: .isDirectory)
      .path(percentEncoded: false)
    let output = """
      worktree \(repoPath)
      HEAD abc
      branch refs/heads/main

      worktree \(livePath)
      HEAD def
      branch refs/heads/live

      worktree \(missingPath)
      HEAD ghi
      branch refs/heads/phantom
      """
    let shell = ShellClient(
      run: { _, _, _ in ShellOutput(stdout: output, stderr: "", exitCode: 0) },
      runLoginImpl: { _, _, _, _ in ShellOutput(stdout: "", stderr: "", exitCode: 0) }
    )
    let client = GitClient(shell: shell)

    let worktrees = try await client.worktrees(for: repoURL)
    let byID = Dictionary(uniqueKeysWithValues: worktrees.map { ($0.id, $0) })

    #expect(byID[WorktreeID(repoPath)]?.isMissing == false)
    #expect(byID[WorktreeID(livePath)]?.isMissing == false)
    #expect(byID[WorktreeID(missingPath)]?.isMissing == true)
  }

  /// Reading these as "no worktrees" would let the sidebar drop saved pins.
  @Test(arguments: [
    "",
    "command not found: git",
    "worktree /repo\nHEAD abc\nbranch refs/heads/main\n\nHEAD def\nbranch refs/heads/feature",
  ])
  func outputThatIsNotAListingThrows(output: String) async {
    let client = Self.client(listing: output)

    await #expect(throws: GitClientError.self) {
      _ = try await client.worktrees(for: URL(filePath: "/repo"))
    }
    await #expect(throws: GitClientError.self) {
      _ = try await client.gitWorktrees(for: URL(filePath: "/repo"))
    }
  }

  @Test func bareOnlyListingIsEmpty() async throws {
    let client = Self.client(listing: "worktree /repo.git\nbare")

    #expect(try await client.worktrees(for: URL(filePath: "/repo.git")).isEmpty)
    #expect(try await client.gitWorktrees(for: URL(filePath: "/repo.git")).isEmpty)
  }

  /// A remote login shell can print a banner before the listing.
  @Test func bannerBeforeTheListingIsIgnored() async throws {
    let client = Self.client(listing: "Welcome\n\nto devbox\n\nworktree /repo\nHEAD abc\nbranch refs/heads/main")

    #expect(try await client.gitWorktrees(for: URL(filePath: "/repo")).map(\.name) == ["main"])
  }

  private static func client(listing: String) -> GitClient {
    GitClient(
      shell: ShellClient(
        run: { _, _, _ in ShellOutput(stdout: listing, stderr: "", exitCode: 0) },
        runLoginImpl: { _, _, _, _ in ShellOutput(stdout: "", stderr: "", exitCode: 0) }
      )
    )
  }

  @Test func repoRootFallsBackToLoginShellWhenDirectExecutionCannotResolveGit() async throws {
    let recorder = GitWorktreeDiscoveryRecorder()
    let shell = ShellClient(
      run: { executableURL, arguments, currentDirectoryURL in
        recorder.recordRun(
          executableURL: executableURL,
          arguments: arguments,
          currentDirectoryURL: currentDirectoryURL
        )
        throw ShellClientError(
          command: "wt root",
          stdout: "",
          stderr: "git: command not found",
          exitCode: 127
        )
      },
      runLoginImpl: { executableURL, arguments, currentDirectoryURL, _ in
        recorder.recordLogin(
          executableURL: executableURL,
          arguments: arguments,
          currentDirectoryURL: currentDirectoryURL
        )
        return ShellOutput(stdout: "/tmp/repo\n", stderr: "", exitCode: 0)
      }
    )
    let client = GitClient(shell: shell)

    let root = try await client.repoRoot(for: URL(fileURLWithPath: "/tmp/repo/worktree"))

    #expect(root.standardizedFileURL.path(percentEncoded: false).hasSuffix("/tmp/repo"))
    #expect(recorder.runInvocations().count == 1)
    #expect(recorder.loginInvocations().count == 1)
    if let invocation = recorder.loginInvocations().first {
      #expect(invocation.arguments == ["root"])
      let normalizedPath = URL(fileURLWithPath: invocation.currentDirectoryPath ?? "")
        .standardizedFileURL
        .path(percentEncoded: false)
        .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
      #expect(normalizedPath == "tmp/repo")
    } else {
      Issue.record("Expected login-shell fallback invocation for repoRoot")
    }
  }

  @Test func worktreesDoNotFallbackToLoginShellForRegularFailures() async {
    let recorder = GitWorktreeDiscoveryRecorder()
    let shell = ShellClient(
      run: { executableURL, arguments, currentDirectoryURL in
        recorder.recordRun(
          executableURL: executableURL,
          arguments: arguments,
          currentDirectoryURL: currentDirectoryURL
        )
        throw ShellClientError(
          command: "git worktree list --porcelain",
          stdout: "",
          stderr: "permission denied",
          exitCode: 1
        )
      },
      runLoginImpl: { executableURL, arguments, currentDirectoryURL, _ in
        recorder.recordLogin(
          executableURL: executableURL,
          arguments: arguments,
          currentDirectoryURL: currentDirectoryURL
        )
        Issue.record("worktrees should not fallback to runLogin for regular command failures")
        return ShellOutput(stdout: "", stderr: "", exitCode: 0)
      }
    )
    let client = GitClient(shell: shell)

    await #expect(throws: GitClientError.self) {
      _ = try await client.worktrees(for: URL(fileURLWithPath: "/tmp/repo"))
    }

    #expect(recorder.runInvocations().count == 1)
    #expect(recorder.loginInvocations().isEmpty)
  }
}
