import Clocks
import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct WorktreeDeletionConfirmationTests {
  private struct CheckFailed: Error {}

  private let clock = TestClock()

  @Test(.dependencies) func namesTheWorktreeAndItsLosses() async {
    let store = makeStore(["login-fix"]) { _, _ in
      WorktreeDeletionLosses(changedFiles: 3, unpushedCommits: 2)
    }
    await store.send(.requestDeleteSidebarItems([target("login-fix")]))
    await store.receive(\.deletionLossesLoaded) {
      $0.alert = deletionAlert(
        ["login-fix"], title: "Delete login-fix?",
        message: "3 changed files and 2 unpushed commits will be lost. "
          + "This deletes the worktree directory and its local branch.")
    }
  }

  @Test(.dependencies) func leavesOutWhatIsZeroAndSaysTheBranchStays() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.deleteBranchOnDeleteWorktree = false }
    let store = makeStore(["login-fix"]) { _, branches in
      #expect(branches.isEmpty)
      return WorktreeDeletionLosses(changedFiles: 1)
    }
    await store.send(.requestDeleteSidebarItems([target("login-fix")]))
    await store.receive(\.deletionLossesLoaded) {
      $0.alert = deletionAlert(
        ["login-fix"], title: "Delete login-fix?",
        message: "1 changed file will be lost. This deletes the worktree directory but keeps the local branch.",
        deletesBranch: false)
    }
  }

  @Test(.dependencies) func namesEveryWorktreeOfALargeBatch() async {
    let names = ["a", "b", "c", "d", "e"]
    let store = makeStore(names) { worktrees, _ in
      #expect(worktrees.map(\.name) == names)
      return WorktreeDeletionLosses(changedFiles: 4, unpushedCommits: 1)
    }
    await store.send(.requestDeleteSidebarItems(names.map(target)))
    await store.receive(\.deletionLossesLoaded) {
      $0.alert = deletionAlert(
        names, title: "Delete 5 worktrees?",
        message: "a, b, c, d, e. 4 changed files and 1 unpushed commit will be lost. "
          + "This deletes 5 worktree directories and 5 local branches.")
    }
  }

  @Test(.dependencies) func failedCheckStillAsksAndSaysSo() async {
    let store = makeStore(["login-fix"]) { _, _ in throw CheckFailed() }
    await store.send(.requestDeleteSidebarItems([target("login-fix")]))
    await store.receive(\.deletionLossesLoaded) { $0.alert = uncheckedAlert }
  }

  @Test(.dependencies) func slowCheckStillAsksAfterTwoSeconds() async {
    let store = makeStore(["login-fix"]) { [clock] _, _ in
      try await clock.sleep(for: .seconds(60))
      return WorktreeDeletionLosses()
    }
    await store.send(.requestDeleteSidebarItems([target("login-fix")]))
    await clock.advance(by: .milliseconds(1900))
    #expect(store.state.alert == nil)
    await clock.advance(by: .milliseconds(100))
    await store.receive(\.deletionLossesLoaded) { $0.alert = uncheckedAlert }
    // The abandoned check is cancelled, not left running.
    await store.finish()
  }

  @Test(.dependencies) func pressingDeleteTwiceAsksOnce() async {
    let store = makeStore(["login-fix"]) { [clock] _, _ in
      try await clock.sleep(for: .seconds(1))
      return WorktreeDeletionLosses()
    }
    await store.send(.requestDeleteSidebarItems([target("login-fix")]))
    await clock.advance(by: .milliseconds(500))
    await store.send(.requestDeleteSidebarItems([target("login-fix")]))
    await clock.advance(by: .seconds(1))
    await store.receive(\.deletionLossesLoaded) {
      $0.alert = deletionAlert(
        ["login-fix"], title: "Delete login-fix?",
        message: "This deletes the worktree directory and its local branch.")
    }
    // A press while the dialog is open starts nothing.
    await store.send(.requestDeleteSidebarItems([target("login-fix")]))
    await store.finish()
  }

  @Test(.dependencies) func keepsAnAlertThatOpenedDuringTheCheck() async {
    let store = makeStore(["login-fix"]) { [clock] _, _ in
      try await clock.sleep(for: .seconds(1))
      return WorktreeDeletionLosses()
    }
    await store.send(.requestDeleteSidebarItems([target("login-fix")]))
    store.exhaustivity = .off
    await store.send(.presentAlert(title: "Other", message: "Read me"))
    let alert = store.state.alert
    #expect(alert != nil)
    await clock.advance(by: .seconds(1))
    await store.receive(\.deletionLossesLoaded)
    #expect(store.state.alert == alert)
    await store.finish()
  }

  @Test(.dependencies) func asksNothingWhenTheWorktreeIsGoneAfterTheCheck() async {
    let store = makeStore(["other"]) { _, _ in WorktreeDeletionLosses() }
    await store.send(.deletionLossesLoaded([target("login-fix")], WorktreeDeletionLosses()))
    await store.receive(\.requestDeleteSidebarItems)
    await store.finish()
  }

  @Test(.dependencies) func asksAgainWhenTheSettingChangedUnderTheDialog() async {
    let store = makeStore(["login-fix"]) { _, branches in
      WorktreeDeletionLosses(unpushedCommits: branches.count)
    }
    await store.send(.requestDeleteSidebarItems([target("login-fix", deletesBranch: false)]))
    await store.receive(\.deletionLossesLoaded) {
      $0.alert = deletionAlert(
        ["login-fix"], title: "Delete login-fix?",
        message: "1 unpushed commit will be lost. This deletes the worktree directory and its local branch.")
    }
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.deleteBranchOnDeleteWorktree = false }
    await store.send(
      .alert(.presented(.confirmDeleteSidebarItems([target("login-fix")], disposition: .gitWorktreeDelete)))
    ) { $0.alert = nil }
    // Nothing is deleted before he has seen the new question.
    await store.receive(\.requestDeleteSidebarItems)
    await store.receive(\.deletionLossesLoaded) {
      $0.alert = deletionAlert(
        ["login-fix"], title: "Delete login-fix?",
        message: "This deletes the worktree directory but keeps the local branch.", deletesBranch: false)
    }
  }

  @Test(.dependencies) func asksAgainWhenTheBranchChangedUnderTheDialog() async {
    var stale = target("login-fix")
    stale.worktree = worktree("login-fix").renamed("old-branch")
    let open = AlertState<RepositoriesFeature.Alert> { TextState("Delete old-branch?") }
    let store = makeStore(["login-fix"], alert: open) { _, _ in WorktreeDeletionLosses() }
    await store.send(.alert(.presented(.confirmDeleteSidebarItems([stale], disposition: .gitWorktreeDelete)))) {
      $0.alert = nil
    }
    await store.receive(\.requestDeleteSidebarItems)
    await store.receive(\.deletionLossesLoaded) {
      $0.alert = deletionAlert(
        ["login-fix"], title: "Delete login-fix?",
        message: "This deletes the worktree directory and its local branch.")
    }
  }

  @Test(.dependencies) func addsTheRepositoryNameOnlyToEqualNames() {
    let feature = RepositoriesFeature()
    var state = RepositoriesFeature.State()
    var targets: [RepositoriesFeature.DeleteWorktreeTarget] = []
    for (repository, name) in [("app", "fix"), ("site", "fix"), ("app", "docs")] {
      let id = RepositoryID("/tmp/\(repository)")
      state.repositories.updateOrAppend(
        Repository(id: id, rootURL: URL(filePath: id.rawValue), name: repository, worktrees: []))
      targets.append(
        RepositoriesFeature.DeleteWorktreeTarget(
          worktreeID: WorktreeID("\(id.rawValue)/\(name)"), repositoryID: id,
          worktree: worktree(name), deletesBranch: true))
    }
    let alert = feature.confirmationAlertForWorktreeDeletion(
      targets, losses: WorktreeDeletionLosses(), state: state)
    #expect(
      alert.message
        == TextState(
          "fix (app), fix (site), docs. This deletes 3 worktree directories and 3 local branches. "
            + "Ignored files such as .env are deleted too."))
  }

  @Test(.dependencies) func saysThatDeletingAMissingWorktreeClosesItsTerminals() {
    var missing = target("login-fix")
    missing.worktree = Worktree(
      id: missing.worktreeID, kind: .git, name: "login-fix", detail: "",
      workingDirectory: URL(filePath: "/tmp/losses-repo/login-fix"),
      repositoryRootURL: URL(filePath: "/tmp/losses-repo"), isMissing: true, isAttached: true)
    let alert = RepositoriesFeature().confirmationAlertForWorktreeDeletion(
      [missing], losses: WorktreeDeletionLosses(), state: RepositoriesFeature.State())
    #expect(
      alert.message
        == TextState("This deletes the orphan worktree entry and its local branch and closes any open terminals."))
  }

  @Test(.dependencies) func checksAgainWhenPartOfTheBatchIsGone() async {
    let store = makeStore(["b"]) { worktrees, _ in
      WorktreeDeletionLosses(changedFiles: worktrees.count)
    }
    await store.send(
      .deletionLossesLoaded([target("a"), target("b")], WorktreeDeletionLosses(changedFiles: 9)))
    await store.receive(\.requestDeleteSidebarItems)
    // Only what is left is checked, so the stale total of 9 is gone.
    await store.receive(\.deletionLossesLoaded) {
      $0.alert = deletionAlert(
        ["b"], title: "Delete b?",
        message: "1 changed file will be lost. This deletes the worktree directory and its local branch.")
    }
  }

  @Test(.dependencies) func removingARemoteRepositoryAsksFirst() async {
    let host = RemoteHost(alias: "devbox")
    let repository = Repository(
      location: .remote(host, path: "/srv/app"), kind: .git, name: "app",
      worktrees: [RepositoriesFeature.remoteMainWorktree(host: host, remotePath: "/srv/app")])
    @Shared(.remoteRepositoryRoots) var remoteRepositoryRoots
    $remoteRepositoryRoots.withLock { $0 = [repository.id.rawValue] }
    var state = RepositoriesFeature.State()
    state.repositories = [repository]
    state.applyCacheRecomputes(.all)
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.repositoryPersistence.loadRoots = { [] }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)

    await store.send(.requestDeleteRepository(repository.id)) {
      $0.alert = AlertState {
        TextState("Remove repository?")
      } actions: {
        ButtonState(role: .destructive, action: .confirmDeleteRepository(repository.id)) {
          TextState("Remove repository")
        }
        ButtonState(role: .cancel) { TextState("Cancel") }
      } message: {
        TextState(
          "This removes the repository from Supacode, with its name, color and pins. "
            + "The files on the server stay.")
      }
    }
    #expect(remoteRepositoryRoots == [repository.id.rawValue])

    await store.send(.alert(.presented(.confirmDeleteRepository(repository.id)))) { $0.alert = nil }
    await store.receive(\.removeRemoteRepository)
    #expect(remoteRepositoryRoots.isEmpty)
    await store.receive(\.repositoriesLoaded)
    await store.skipInFlightEffects(strict: false)
  }

  private var uncheckedAlert: AlertState<RepositoriesFeature.Alert> {
    deletionAlert(
      ["login-fix"], title: "Delete login-fix?",
      message: "Changes could not be checked and may be lost. "
        + "This deletes the worktree directory and its local branch.")
  }

  private func deletionAlert(
    _ names: [String], title: String, message: String, deletesBranch: Bool = true
  ) -> AlertState<RepositoriesFeature.Alert> {
    AlertState {
      TextState(title)
    } actions: {
      ButtonState(
        role: .destructive,
        action: .confirmDeleteSidebarItems(
          names.map { target($0, deletesBranch: deletesBranch) }, disposition: .gitWorktreeDelete)
      ) {
        TextState(names.count == 1 ? "Delete worktree" : "Delete \(names.count) worktrees")
      }
      ButtonState(role: .cancel) { TextState("Cancel") }
    } message: {
      TextState(message + " Ignored files such as .env are deleted too.")
    }
  }

  private func target(_ name: String) -> RepositoriesFeature.DeleteWorktreeTarget {
    target(name, deletesBranch: true)
  }

  private func target(_ name: String, deletesBranch: Bool) -> RepositoriesFeature.DeleteWorktreeTarget {
    RepositoriesFeature.DeleteWorktreeTarget(
      worktreeID: worktree(name).id, repositoryID: "/tmp/losses-repo",
      worktree: worktree(name), deletesBranch: deletesBranch)
  }

  private func worktree(_ name: String) -> Worktree {
    Worktree(
      id: WorktreeID("/tmp/losses-repo/\(name)"), name: name, detail: "",
      workingDirectory: URL(filePath: "/tmp/losses-repo/\(name)"),
      repositoryRootURL: URL(filePath: "/tmp/losses-repo"))
  }

  private func makeStore(
    _ names: [String],
    alert: AlertState<RepositoriesFeature.Alert>? = nil,
    deletionLosses: @escaping @Sendable ([Worktree], [String]) async throws -> WorktreeDeletionLosses
  ) -> TestStoreOf<RepositoriesFeature> {
    let root = URL(filePath: "/tmp/losses-repo")
    var state = RepositoriesFeature.State()
    state.repositories = [
      Repository(
        id: "/tmp/losses-repo", rootURL: root, name: "repo",
        worktrees: IdentifiedArray(
          uniqueElements: names.map(worktree)))
    ]
    state.alert = alert
    state.applyCacheRecomputes(.all)
    return TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.gitClient.deletionLosses = deletionLosses
    }
  }
}

struct GitClientDeletionLossesTests {
  @Test func countsChangedFilesAndCommitsOnNoRemote() async throws {
    try await withRepository { repo in
      let login = try await repo.addWorktree("login-fix", ["-b", "login-fix"])
      try await repo.commit("pushed", in: login)
      try await repo.git(["push", "origin", "login-fix"], in: login)
      try await repo.commit("local 1", in: login)
      try await repo.commit("local 2", in: login)
      try repo.write("README.md", in: login)
      try repo.write("staged.txt", in: login)
      try await repo.git(["add", "staged.txt"], in: login)
      try repo.write("new/untracked.txt", in: login)
      try repo.write("build.log", in: login)

      #expect(
        try await repo.losses([login], deleteBranches: true)
          == WorktreeDeletionLosses(changedFiles: 3, unpushedCommits: 2))
      // The branch stays, and its commits with it.
      #expect(
        try await repo.losses([login], deleteBranches: false) == WorktreeDeletionLosses(changedFiles: 3))
    }
  }

  @Test func countsASharedCommitOnlyWhenEveryBranchHoldingItGoes() async throws {
    try await withRepository { repo in
      let first = try await repo.addWorktree("first", ["-b", "first"])
      try await repo.commit("shared", in: first)
      let second = try await repo.addWorktree("second", ["-b", "second", "first"])

      #expect(try await repo.losses([first], deleteBranches: true).unpushedCommits == 0)
      #expect(
        try await repo.losses([first, second], deleteBranches: true)
          == WorktreeDeletionLosses(unpushedCommits: 1))
    }
  }

  @Test func countsCommitsOnADetachedHead() async throws {
    try await withRepository { repo in
      let probe = try await repo.addWorktree("probe", ["--detach"], isAttached: false)
      #expect(try await repo.losses([probe], deleteBranches: true) == WorktreeDeletionLosses())
      try await repo.commit("detached", in: probe)
      #expect(
        try await repo.losses([probe], deleteBranches: false) == WorktreeDeletionLosses(unpushedCommits: 1))
    }
  }

  @Test func keepsTheBranchADetachedWorktreeIsNamedAfter() async throws {
    try await withRepository { repo in
      let topic = try await repo.addWorktree("topic", ["-b", "topic"])
      try await repo.commit("on the branch", in: topic)
      try await repo.git(["checkout", "--detach"], in: topic)
      let detached = repo.worktree("topic", isAttached: false)

      #expect(try await repo.losses([detached], deleteBranches: true) == WorktreeDeletionLosses())
    }
  }

  @Test func leavesOutCommitsATagHolds() async throws {
    try await withRepository { repo in
      let release = try await repo.addWorktree("release", ["-b", "release"])
      try await repo.commit("tagged", in: release)
      try await repo.git(["tag", "v1"], in: release)
      try await repo.commit("after the tag", in: release)

      #expect(
        try await repo.losses([release], deleteBranches: true) == WorktreeDeletionLosses(unpushedCommits: 1))
    }
  }

  @Test func countsAChangedSubmoduleGitIsToldToIgnore() async throws {
    try await withRepository { repo in
      let vendor = try await repo.addWorktree("vendor", ["-b", "vendor"])
      let origin = repo.base.appending(path: "origin.git").path(percentEncoded: false)
      try await repo.git(
        ["-c", "protocol.file.allow=always", "submodule", "add", "-b", "main", origin, "lib"], in: vendor)
      try await repo.commit("add lib", in: vendor)
      try await repo.git(["config", "submodule.lib.ignore", "all"], in: vendor)
      try repo.write("lib/README.md", in: vendor)

      #expect(try await repo.losses([vendor], deleteBranches: false) == WorktreeDeletionLosses(changedFiles: 1))
    }
  }

  @Test func countsTheBranchOfAMissingWorktree() async throws {
    try await withRepository { repo in
      let gone = try await repo.addWorktree("gone", ["-b", "gone"])
      try await repo.commit("only here", in: gone)
      try FileManager.default.removeItem(at: gone.workingDirectory)

      #expect(
        try await repo.losses([repo.worktree("gone", isMissing: true)], deleteBranches: true)
          == WorktreeDeletionLosses(unpushedCommits: 1))
    }
  }

  @Test func throwsWhenAWorktreeCannotBeRead() async throws {
    try await withRepository { repo in
      let unreadable = repo.worktree("never-created", isAttached: false)
      await #expect(throws: GitClientError.self) {
        try await repo.losses([unreadable], deleteBranches: true)
      }
    }
  }

  private func withRepository(_ body: (LossesRepository) async throws -> Void) async throws {
    let base = FileManager.default.temporaryDirectory.appending(path: "supacode-losses-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: base) }
    let repo = LossesRepository(base: base)
    let main = repo.worktree("main")
    try FileManager.default.createDirectory(at: main.workingDirectory, withIntermediateDirectories: true)
    try await repo.git(["init", "-b", "main"], in: main)
    try "*.log\n".write(to: main.workingDirectory.appending(path: ".gitignore"), atomically: true, encoding: .utf8)
    try "hello\n".write(to: main.workingDirectory.appending(path: "README.md"), atomically: true, encoding: .utf8)
    try await repo.git(["add", "."], in: main)
    try await repo.commit("init", in: main)
    try await repo.git(["init", "--bare", "../origin.git"], in: main)
    try await repo.git(["remote", "add", "origin", "../origin.git"], in: main)
    try await repo.git(["push", "origin", "main"], in: main)
    try await body(repo)
  }
}

private struct LossesRepository {
  struct CommandFailed: Error { let output: String }

  let base: URL

  func worktree(_ name: String, isAttached: Bool = true, isMissing: Bool = false) -> Worktree {
    Worktree(
      location: .local(workingDirectory: base.appending(path: name), repositoryRoot: base.appending(path: "main")),
      kind: .git, name: name, detail: "", isMissing: isMissing, isAttached: isAttached)
  }

  func addWorktree(_ name: String, _ options: [String], isAttached: Bool = true) async throws -> Worktree {
    let path = base.appending(path: name).path(percentEncoded: false)
    // Options carry an optional start point, which follows the path.
    let flags = options.prefix(2)
    try await git(["worktree", "add"] + flags + [path] + options.dropFirst(2), in: worktree("main"))
    return worktree(name, isAttached: isAttached)
  }

  func commit(_ message: String, in worktree: Worktree) async throws {
    try await git(["commit", "--allow-empty", "-m", message], in: worktree)
  }

  func write(_ path: String, in worktree: Worktree) throws {
    let url = worktree.workingDirectory.appending(path: path)
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try "changed\n".write(to: url, atomically: true, encoding: .utf8)
  }

  func losses(_ worktrees: [Worktree], deleteBranches: Bool) async throws -> WorktreeDeletionLosses {
    try await GitClient().deletionLosses(
      of: worktrees, branches: deleteBranches ? worktrees.filter(\.isAttached).map(\.name) : [])
  }

  func git(_ arguments: [String], in worktree: Worktree) async throws {
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/git")
    process.arguments =
      ["-C", worktree.workingDirectory.path(percentEncoded: false), "-c", "user.name=T", "-c", "user.email=t@t"]
      + arguments
    // Hermetic git: the user's global config must not leak in.
    process.environment = ProcessInfo.processInfo.environment.merging([
      "GIT_CONFIG_GLOBAL": "/dev/null",
      "GIT_CONFIG_SYSTEM": "/dev/null",
    ]) { _, override in override }
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = pipe
    try await process.runToExit()
    let output = String(bytes: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
    guard process.terminationStatus == 0 else { throw CommandFailed(output: output) }
  }
}
