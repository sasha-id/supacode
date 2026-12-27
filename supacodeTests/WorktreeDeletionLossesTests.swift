import Clocks
import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import OrderedCollections
import SwiftUI
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
@Suite(.dependency(\.date, .constant(Date(timeIntervalSince1970: 0))))
struct DeletionQuestionTests {
  private struct CheckFailed: Error {}

  private let clock = TestClock()

  @Test(.dependencies) func namesTheWorktreeAndItsLosses() async {
    let store = makeStore(["login-fix"]) { worktree, _ in
      DeletionDetails(
        changedFiles: .init(["a.swift", "b.swift"]), unpushedCommits: .init(["Fix login"]),
        ignored: .init([".env"]), checkedOutBranch: worktree.name)
    }
    await store.send(.requestDeleteSidebarItems([target("login-fix")]))
    // It opens at once and says that it is still looking.
    #expect(store.state.deletionQuestion?.title == "Delete login-fix?")
    #expect(store.state.deletionQuestion?.isChecking == true)
    #expect(store.state.deletionQuestion?.text == nil)
    #expect(store.state.deletionQuestion?.canDelete == false)
    await store.receive(\.deletionQuestion.lossesChecked)

    let question = store.state.deletionQuestion
    #expect(
      question?.text == "This cannot be undone. These exist only in this worktree and will be lost:")
    #expect(question?.note == "The local branch is deleted too, because it is checked out here.")
    #expect(question?.deleteTitle == "Delete Worktree")
    #expect(question?.canDelete == true)
    let facts = DeletionLossesView.facts(details: question?.items[0].details, agents: [], otherTerminals: 0)
    #expect(facts.map(\.title) == ["2 changed files", "1 commit that is not pushed", "1 ignored file or folder"])
    #expect(facts.map(\.detail) == ["a.swift, b.swift", "Fix login", ".env"])
  }

  @Test(.dependencies) func saysWhenNothingIsLost() async {
    let store = makeStore(["login-fix"])
    await ask(store, ["login-fix"])
    #expect(
      store.state.deletionQuestion?.text
        == "Nothing is lost: no changed files, no ignored files, and every commit is pushed.")
    #expect(store.state.deletionQuestion?.note == "The folder and its local branch are deleted.")
  }

  @Test(
    .dependencies,
    arguments: [
      (true, "The two local branches are deleted too, because each is checked out in its worktree."),
      (false, "The local branches stay."),
    ])
  func saysWhatHappensToTheBranchesOfCleanWorktrees(deletesBranches: Bool, note: String) async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.deleteBranchOnDeleteWorktree = deletesBranches }
    let store = makeStore(["a", "b"])
    await ask(store, ["a", "b"])
    #expect(store.state.deletionQuestion?.note == note)
  }

  @Test(.dependencies) func saysPushedOnlyWhenEveryCommitIs() async {
    let store = makeStore(["a", "b"]) { worktree, _ in
      DeletionDetails(checkedOutBranch: worktree.name, commitsKeptOn: worktree.name == "a" ? "main" : nil)
    }
    await ask(store, ["a"])
    #expect(
      store.state.deletionQuestion?.text
        == "Nothing is lost: no changed files, no ignored files, and every commit is also on main.")
    await store.send(.deletionQuestion(.dismiss))
    await ask(store, ["a", "b"])
    #expect(
      store.state.deletionQuestion?.text == "Nothing is lost: no changed files, no ignored files, "
        + "and every commit is pushed or on another local branch or tag.")
  }

  @Test(.dependencies) func branchKeptWhenNotCheckedOut() async {
    let store = makeStore(["login-fix"]) { _, _ in DeletionDetails(checkedOutBranch: "spike") }
    await ask(store, ["login-fix"])
    #expect(
      store.state.deletionQuestion?.text == "Nothing is lost: no changed files and no ignored files.")
    #expect(
      store.state.deletionQuestion?.note
        == "The local branch stays, because this folder has another one checked out: spike.")
  }

  @Test(.dependencies) func branchKeptWhenTheSettingSaysSo() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.deleteBranchOnDeleteWorktree = false }
    let store = makeStore(["login-fix"]) { worktree, branches in
      #expect(branches.isEmpty)
      return DeletionDetails(checkedOutBranch: worktree.name)
    }
    await ask(store, ["login-fix"])
    #expect(store.state.deletionQuestion?.note == "The local branch stays.")
  }

  @Test(.dependencies) func unknownWhenGitFails() async {
    let store = makeStore(["login-fix"]) { _, _ in throw CheckFailed() }
    await ask(store, ["login-fix"])
    expectUnknown(store.state.deletionQuestion)
  }

  @Test(.dependencies) func unknownAfterTwoSeconds() async {
    let store = makeStore(["login-fix"]) { [clock] _, _ in
      try await clock.sleep(for: .seconds(60))
      return DeletionDetails()
    }
    await store.send(.requestDeleteSidebarItems([target("login-fix")]))
    await store.receive(\.deletionQuestion.checkLosses)
    await clock.advance(by: .milliseconds(1900))
    #expect(store.state.deletionQuestion?.isChecking == true)
    await clock.advance(by: .milliseconds(100))
    await store.receive(\.deletionQuestion.lossesChecked)
    expectUnknown(store.state.deletionQuestion)
    // The abandoned check is cancelled, not left running.
    await store.finish()
  }

  @Test(.dependencies) func unknownIsConfirmedWithoutAnotherCheck() async {
    let checks = LockIsolated(0)
    let store = makeStore(["login-fix"]) { _, _ in
      checks.withValue { $0 += 1 }
      throw CheckFailed()
    }
    await ask(store, ["login-fix"])
    await store.send(.deletionQuestion(.presented(.deleteTapped)))
    await store.receive(\.deletionQuestion.delegate.delete)
    await store.receive(\.deleteSidebarItemConfirmed)
    #expect(checks.value == 1)
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func aRowNamesItsAgentBeforeItsFiles() async throws {
    let store = makeStore(["a"]) { worktree, _ in
      DeletionDetails(
        changedFiles: .init(["x", "y"]), ignored: .init([".env", "build"]), checkedOutBranch: worktree.name)
    }
    await ask(store, ["a"])
    let asked = try #require(store.state.deletionQuestion?.items.first)
    let item = DeletionQuestionFeature.Item(
      target: asked.target, worktree: asked.worktree, title: asked.title, status: .waiting,
      agents: [AgentStatus(agent: .claude, surfaceID: UUID(), state: ActivityState(.waiting))],
      surfaces: [], openPullRequest: nil, isArchived: false, check: asked.check)
    #expect(item.summary == "Claude Code needs you, 2 changed files, .env and 1 more")
  }

  @Test(.dependencies) func severalSortByWhatTheyLose() async {
    let store = makeStore(["a", "b", "c", "d"]) { worktree, branches in
      #expect(branches == ["a", "b", "c", "d"])
      guard worktree.name != "c" else { throw CheckFailed() }
      return DeletionDetails(
        changedFiles: .init(worktree.name == "b" ? ["x", "y"] : []),
        ignored: .init(worktree.name == "b" ? [".env", "build"] : []),
        checkedOutBranch: worktree.name)
    }
    await ask(store, ["a", "b", "c", "d"])
    let question = store.state.deletionQuestion
    #expect(question?.title == "Delete 4 worktrees?")
    #expect(question?.losing.map(\.title) == ["b"])
    #expect(question?.unchecked.map(\.title) == ["c"])
    #expect(question?.harmless.map(\.title) == ["a", "d"])
    #expect(question?.losing.first?.summary == "2 changed files, .env and 1 more")
    #expect(question?.unchecked.first?.summary == "could not be checked")
    #expect(
      question?.text
        == "This cannot be undone. One of them holds something that exists nowhere else. "
        + "Supacode could not check one of them. Changed files, commits and ignored files in them may be lost.")
    #expect(question?.deleteTitle == "Delete Anyway")
  }

  @Test(.dependencies) func pressingDeleteTwiceAsksOnce() async {
    let store = makeStore(["login-fix"])
    await ask(store, ["login-fix"])
    let question = store.state.deletionQuestion
    await store.send(.requestDeleteSidebarItems([target("login-fix")]))
    await store.finish()
    #expect(store.state.deletionQuestion == question)
  }

  @Test(.dependencies) func confirmingDeletesWhatWasAsked() async {
    let store = makeStore(["a", "b"])
    await ask(store, ["a"])
    await store.send(.deletionQuestion(.presented(.deleteTapped)))
    await store.receive(\.deletionQuestion.lossesChecked)
    await store.receive(\.deletionQuestion.delegate.delete)
    #expect(store.state.deletionQuestion == nil)
    await store.receive(\.deleteSidebarItemConfirmed)
    await store.receive(\.worktreeDeleted)
    #expect(store.state.repositories[0].worktrees.map(\.name) == ["b"])
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func confirmAfterChangeAsksAgain() async {
    let files = LockIsolated(["a.swift"])
    let removals = LockIsolated(0)
    let store = makeStore(["login-fix"], removals: removals) { worktree, _ in
      DeletionDetails(changedFiles: .init(files.value), checkedOutBranch: worktree.name)
    }
    await ask(store, ["login-fix"])
    files.setValue(["a.swift", "b.swift"])
    await store.send(.deletionQuestion(.presented(.deleteTapped)))
    #expect(store.state.deletionQuestion?.canDelete == false)
    await store.receive(\.deletionQuestion.lossesChecked)
    await store.finish()
    #expect(removals.value == 0)
    #expect(store.state.deletionQuestion?.items[0].details?.changedFiles.count == 2)
    #expect(
      store.state.deletionQuestion?.text?.hasPrefix("Something changed since you were asked.") == true)
    #expect(store.state.deletionQuestion?.canDelete == true)

    // Less than what he accepted is no news.
    files.setValue(["b.swift"])
    await store.send(.deletionQuestion(.presented(.deleteTapped)))
    await store.receive(\.deletionQuestion.delegate.delete)
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func confirmAsksAgainWhenGitStopsAnswering() async {
    let fails = LockIsolated(false)
    let removals = LockIsolated(0)
    let store = makeStore(["login-fix"], removals: removals) { worktree, _ in
      if fails.value { throw CheckFailed() }
      return DeletionDetails(checkedOutBranch: worktree.name)
    }
    await ask(store, ["login-fix"])
    fails.setValue(true)
    await store.send(.deletionQuestion(.presented(.deleteTapped)))
    await store.receive(\.deletionQuestion.lossesChecked)
    await store.finish()
    #expect(removals.value == 0)
    #expect(store.state.deletionQuestion?.deleteTitle == "Delete Anyway")
  }

  @Test(.dependencies) func confirmAsksAgainWhenTheSettingChanged() async {
    let removals = LockIsolated(0)
    let store = makeStore(["login-fix"], removals: removals)
    await ask(store, ["login-fix"])
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.deleteBranchOnDeleteWorktree = false }
    await store.send(.deletionQuestion(.presented(.deleteTapped)))
    await store.receive(\.deletionQuestion.delegate.delete)
    await store.receive(\.requestDeleteSidebarItems)
    await store.receive(\.deletionQuestion.lossesChecked)
    #expect(store.state.deletionQuestion?.note == "The local branch stays.")
    #expect(removals.value == 0)
  }

  /// The gate found more after the question was answered, such as work a delete script made.
  @Test(.dependencies) func asksAgainWhenTheGateFindsMore() async {
    let removals = LockIsolated(0)
    let orders = LockIsolated<[DeletionOrder]>([])
    let store = makeStore(
      ["login-fix"], removals: removals,
      verdict: { order in
        orders.withValue { $0.append(order) }
        return .moreLosses
      })
    let origin = DeletionOrigin(background: true, ackToken: 7)
    await store.send(.requestDeleteSidebarItems([target("login-fix")], origin: origin))
    await store.receive(\.deletionQuestion.lossesChecked)
    await store.send(.deletionQuestion(.presented(.deleteTapped)))
    await store.receive(\.deletionQuestion.delegate.delete)
    await store.receive(\.requestDeleteSidebarItems)
    await store.receive(\.deletionQuestion.lossesChecked)
    #expect(removals.value == 0)
    #expect(store.state.deletionQuestion?.hasChanged == true)
    #expect(store.state.deletionQuestion?.origin == origin)
    #expect(orders.value.map(\.confirmed) == [DeletionDetails(checkedOutBranch: "login-fix")])
    await store.finish()
  }

  @Test(.dependencies) func aMergedBranchThatIsNotCheckedOutKeepsTheWorktree() async {
    let removals = LockIsolated(0)
    let store = makeStore(["login-fix"], removals: removals, verdict: { _ in .otherBranch })
    await store.send(
      .deleteSidebarItemConfirmed(
        worktree("login-fix").id, "/tmp/losses-repo",
        order: DeletionOrder(worktree: worktree("login-fix"), mergedBranch: "login-fix")))
    await store.finish()
    #expect(removals.value == 0)
    #expect(store.state.sidebarItems[id: worktree("login-fix").id]?.lifecycle == .idle)
    #expect(store.state.messages.isEmpty)
  }

  @Test(.dependencies) func saysWhenTheBranchStays() async {
    let store = makeStore(
      ["login-fix"], verdict: { .proceed($0.worktree, deletesBranch: false, keptBranch: "login-fix") })
    await store.send(.deleteSidebarItemConfirmed(worktree("login-fix").id, "/tmp/losses-repo"))
    await store.receive(\.worktreeDeleted)
    await store.receive(\.showMessage)
    #expect(store.state.messages.first?.subject == .init("login-fix"))
    #expect(store.state.messages.first?.detail?.hasPrefix("Its local branch stays") == true)
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func asksAgainWhenAnAgentStartedMeanwhile() async {
    let removals = LockIsolated(0)
    let store = makeStore(["login-fix"], removals: removals)
    await ask(store, ["login-fix"])
    let agent = AgentStatus(agent: .codex, surfaceID: UUID(), state: ActivityState(.working))
    await store.send(
      .sidebarItems(
        .element(
          id: worktree("login-fix").id,
          action: .agentSnapshotChanged(.init(statuses: [agent], isWorking: true)))))
    await store.send(.deletionQuestion(.presented(.deleteTapped)))
    await store.receive(\.requestDeleteSidebarItems)
    await store.receive(\.deletionQuestion.lossesChecked)
    #expect(removals.value == 0)
    #expect(store.state.deletionQuestion?.items.first?.agents == [agent])
    await store.finish()
  }

  @Test(.dependencies) func checksFourWorktreesAtATime() async {
    let started = LockIsolated(0)
    let names = ["a", "b", "c", "d", "e", "f"]
    let store = makeStore(names) { [clock] worktree, _ in
      started.withValue { $0 += 1 }
      try await clock.sleep(for: .milliseconds(500))
      return DeletionDetails(checkedOutBranch: worktree.name)
    }
    await store.send(.requestDeleteSidebarItems(names.map(target)))
    await store.receive(\.deletionQuestion.checkLosses)
    await clock.advance(by: .milliseconds(100))
    #expect(started.value == 4)
    await clock.advance(by: .milliseconds(400))
    await clock.advance(by: .milliseconds(500))
    await store.receive(\.deletionQuestion.lossesChecked)
    #expect(started.value == 6)
    #expect(store.state.deletionQuestion?.harmless.count == 6)
  }

  @Test func namesWhereALinkOrCommandWantsToDelete() {
    var question = question(about: item("login-fix", isMissing: false))
    question.origin = DeletionOrigin()
    question.items[0].repositoryName = "atlas-web"
    #expect(question.text == "A link or a command asks for this, in atlas-web.")
  }

  @Test func uncheckedSubmodulesAreNeverNothing() {
    var question = question(about: item("login-fix", isMissing: false))
    question.items[0].check = .known(DeletionDetails(checkedOutBranch: "login-fix", hasUncheckedSubmodules: true))
    #expect(
      question.text == "This cannot be undone. The contents of its submodules were not checked and may be lost.")
    #expect(question.deleteTitle == "Delete Anyway")
    #expect(question.archiveNote == "Archive Instead keeps the folder and the branch.")
  }

  @Test(.dependencies) func archiveInsteadDeletesNothing() async {
    let removals = LockIsolated(0)
    let store = makeStore(["login-fix"], removals: removals)
    await ask(store, ["login-fix"])
    await store.send(.deletionQuestion(.presented(.archiveTapped)))
    await store.receive(\.deletionQuestion.delegate.archive)
    #expect(store.state.deletionQuestion == nil)
    await store.receive(\.archiveWorktreeConfirmed)
    await store.receive(\.archiveWorktreeApplied)
    #expect(store.state.isWorktreeArchived(worktree("login-fix").id))
    #expect(removals.value == 0)
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func namesTheDeleteScriptAndAsksAgainWhenItChanges() async throws {
    @Shared(.repositorySettings(Self.root)) var settings
    $settings.withLock {
      $0.deleteScript = "make clean"
      $0.archiveScript = "make pack"
    }
    let store = makeStore(["login-fix"])
    await ask(store, ["login-fix"])
    let fact = store.state.deletionQuestion?.scriptFacts.first
    #expect(fact?.title == "The delete script runs first")
    #expect(fact?.detail == "make clean")
    #expect(store.state.deletionQuestion?.archiveNote?.hasSuffix("It runs the archive script first.") == true)

    $settings.withLock { $0.deleteScript = "rm -rf ~" }
    await store.send(.deletionQuestion(.presented(.deleteTapped)))
    await store.receive(\.deletionQuestion.delegate.delete)
    await store.receive(\.requestDeleteSidebarItems)
    #expect(store.state.deletionQuestion?.hasChanged == true)
    #expect(store.state.deletionQuestion?.scriptFacts.first?.detail == "rm -rf ~")
    await store.skipInFlightEffects(strict: false)
  }

  @Test func archiveInsteadSaysHowLongItKeeps() {
    var question = question(about: item("login-fix", isMissing: false))
    question.items[0].check = .known(DeletionDetails(checkedOutBranch: "login-fix"))
    question.archiveKeepsFor = .oneDay
    #expect(question.archiveNote == "Archive Instead keeps the folder and the branch for 1 day.")
  }

  @Test func noKeyDeletesWhatALinkAskedForNorAnythingUnread() {
    var question = question(about: item("login-fix", isMissing: false))
    question.items[0].check = .known(DeletionDetails(checkedOutBranch: "login-fix"))
    let unread = DeletionQuestionView.actions(question, isRead: false) { _ in }
    #expect(unread.filter { !$0.isDisabled }.map(\.title) == ["Cancel"])
    question.origin = DeletionOrigin()
    let actions = DeletionQuestionView.actions(question) { _ in }
    #expect(actions.flatMap(\.shortcuts) == [KeyboardShortcut(.escape, modifiers: [])])
  }

  @Test(.dependencies) func returnDoesNotDelete() async throws {
    let store = makeStore(["login-fix"])
    await ask(store, ["login-fix"])
    let question = try #require(store.state.deletionQuestion)
    let actions = DeletionQuestionView.actions(question) { _ in }
    #expect(actions.map(\.title) == ["Archive Instead", "Cancel", "Delete Worktree"])
    #expect(actions.last?.shortcuts == [KeyboardShortcut(.return, modifiers: .command)])
    #expect(!actions.flatMap(\.shortcuts).contains(KeyboardShortcut(.return, modifiers: [])))
  }

  @Test(.dependencies) func mainWorktreeIsRefused() async throws {
    let main = Worktree(
      id: "/tmp/losses-repo", name: "main", detail: "", workingDirectory: Self.root, repositoryRootURL: Self.root)
    let store = makeStore([], main: main)
    await store.send(
      .requestDeleteSidebarItems([.init(worktreeID: main.id, repositoryID: "/tmp/losses-repo")]))
    let question = try #require(store.state.deletionQuestion)
    #expect(question.title == "main cannot be deleted")
    #expect(
      question.text == "It is the folder of the repository itself. "
        + "You can remove repo from Supacode; its files stay on disk.")
    let actions = DeletionQuestionView.actions(question) { _ in }
    #expect(actions.map(\.title) == ["OK"])
    await store.send(.deletionQuestion(.presented(.deleteTapped)))
    await store.finish()
    #expect(store.state.deletionQuestion == question)
  }

  @Test func missingFolder() {
    var question = question(about: item("login-fix", isMissing: true))
    question.items[0].check = .known(
      DeletionDetails(unpushedCommits: .init(["Only here"]), checkedOutBranch: "login-fix"))
    #expect(
      question.text == "Its folder is missing, so only the entry in the list and the local branch are left. "
        + "1 commit is not pushed and will be lost.")
    #expect(question.note == nil)
    #expect(!question.offersArchive)
    question.items[0].check = .unknown
    #expect(question.text?.hasSuffix("Its commits could not be checked and may be lost.") == true)
  }

  @Test func namesTheAgentsThatStop() {
    let agents = [
      AgentStatus(agent: .claude, surfaceID: UUID(), state: ActivityState(.waiting)),
      AgentStatus(agent: .codex, surfaceID: UUID(), state: ActivityState(.working)),
      AgentStatus(agent: .codex, surfaceID: UUID(), state: ActivityState(.working)),
    ]
    let facts = DeletionLossesView.facts(details: nil, agents: agents, otherTerminals: 2)
    #expect(facts.map(\.title) == ["Claude Code needs you", "Codex is working in 2 tabs"])
    #expect(facts.map(\.detail) == ["It will be stopped", "They will be stopped, with 2 other terminals"])
  }

  @Test(.dependencies) func addsTheRepositoryNameOnlyToEqualNames() {
    var state = RepositoriesFeature.State()
    var targets: [RepositoriesFeature.DeleteWorktreeTarget] = []
    for (repository, name) in [("app", "fix"), ("site", "fix"), ("app", "docs")] {
      let id = RepositoryID("/tmp/\(repository)")
      state.repositories.updateOrAppend(
        Repository(id: id, rootURL: URL(filePath: id.rawValue), name: repository, worktrees: []))
      targets.append(
        .init(
          worktreeID: WorktreeID("\(id.rawValue)/\(name)"), repositoryID: id,
          worktree: worktree(name), deletesBranch: true))
    }
    let question = DeletionQuestionFeature.State(targets: targets, in: state)
    #expect(question.items.map(\.repositoryName) == ["app", "site", nil])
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

    await store.send(.requestDeleteRepository(repository.id))
    #expect(store.state.removalQuestion?.title == "Remove app from Supacode?")
    #expect(
      store.state.removalQuestion?.text
        == "All files stay on the server. Its name, color and pins in Supacode do not. "
        + "What runs in its terminals on \(host.alias) will be stopped. No agent is running in it.")
    #expect(remoteRepositoryRoots == [repository.id.rawValue])

    await store.send(.removalQuestion(.presented(.remove)))
    #expect(store.state.removalQuestion == nil)
    await store.receive(\.removeRemoteRepository)
    #expect(remoteRepositoryRoots.isEmpty)
    await store.receive(\.repositoriesLoaded)
    await store.skipInFlightEffects(strict: false)
  }

  // MARK: - A shorter period for archived worktrees

  @Test(.dependencies) func shorterPeriodDeletesOnlyWhatItNamed() async {
    let orders = LockIsolated<[DeletionOrder]>([])
    let store = makeStore(
      ["old", "new"], archivedDaysAgo: ["old": 10, "new": 1],
      details: { worktree, _ in
        DeletionDetails(changedFiles: .init(["a.swift"]), checkedOutBranch: worktree.name)
      },
      verdict: { order in
        orders.withValue { $0.append(order) }
        return .moreLosses
      })
    await store.send(.shorterArchivePeriodRequested(.sevenDays))
    await store.receive(\.expiryQuestion.lossesChecked)
    let question = store.state.expiryQuestion
    #expect(question?.items.map(\.title) == ["old"])
    #expect(question?.items.first?.repositoryName == "repo")
    #expect(question?.items.first?.summary == "1 changed file")
    #expect(question?.expiryTitle == "Delete 1 archived worktree now?")
    #expect(
      question?.expiryText == "It was archived more than 7 days ago. "
        + "Uncommitted changes, ignored files such as .env and its local branch are lost.")

    await store.send(.expiryQuestion(.presented(.deleteTapped)))
    await store.receive(\.delegate.archivePeriodAccepted)
    #expect(store.state.expiryQuestion == nil)
    // Settings answers with the new period, and the one sweep takes what was approved.
    await store.send(.setAutoDeleteArchivedWorktreesAfterDays(.sevenDays))
    await store.receive(\.requestDeleteSidebarItems)
    #expect(orders.value.map(\.worktree.name) == ["old"])
    #expect(orders.value.first?.confirmed?.changedFiles == .init(["a.swift"]))
    // Its delete script made more: it asks, and no later sweep takes it unasked.
    #expect(store.state.sidebar.archivedWorktrees.allSatisfy { $0.archivedAt > Self.now - 7 * 86400 })
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func shorterPeriodSparesWhatItCouldNotName() async {
    let store = makeStore(["new"], archivedDaysAgo: ["new": 1])
    store.state.$sidebar.withLock { sidebar in
      sidebar.insert(
        worktree: "/tmp/unloaded/old", in: "/tmp/unloaded", bucket: .archived,
        item: .init(archivedAt: Self.now - 10 * 86400))
    }
    await store.send(.shorterArchivePeriodRequested(.sevenDays))
    await store.receive(\.delegate.archivePeriodAccepted)
    #expect(store.state.expiryQuestion == nil)
    #expect(
      store.state.sidebar.sections["/tmp/unloaded"]?.buckets[.archived]?.items["/tmp/unloaded/old"]?.archivedAt
        == Self.now)
  }

  @Test(.dependencies) func cancelKeepsThePeriod() async {
    let store = makeStore(["old"], archivedDaysAgo: ["old": 10])
    await store.send(.shorterArchivePeriodRequested(.sevenDays))
    await store.receive(\.expiryQuestion.lossesChecked)
    await store.send(.expiryQuestion(.presented(.cancelTapped)))
    await store.receive(\.expiryQuestion.dismiss)
    await store.finish()
    #expect(store.state.autoDeleteArchivedWorktreesAfterDays == nil)
    #expect(store.state.approvedExpiries.isEmpty)
  }

  // MARK: - The automatic delete

  @Test(.dependencies) func anExpiredWorktreeWithUnsavedWorkStaysArchived() async {
    @Shared(.repositorySettings(Self.root)) var settings
    $settings.withLock { $0.deleteScript = "make clean" }
    let looks = LockIsolated(0)
    let removals = LockIsolated(0)
    let store = makeStore(
      ["old"], archivedDaysAgo: ["old": 10], removals: removals,
      verdict: { _ in
        looks.withValue { $0 += 1 }
        return .unsavedWork(DeletionDetails(changedFiles: .init(["a", "b", "c"]), unpushedCommits: .init(["d"])))
      })
    await store.send(.setAutoDeleteArchivedWorktreesAfterDays(.sevenDays))
    await store.receive(\.automaticDeletionKept)
    #expect(store.state.messages.map(\.title) == ["old stays archived"])
    #expect(store.state.messages.first?.detail == "Not deleted, 3 uncommitted changes, 1 commit only here")
    #expect(store.state.messages.first?.action == .delete(target("old")))
    #expect(store.state.isWorktreeArchived(worktree("old").id))
    // The delete script did not start.
    #expect(store.state.deletionOrders.isEmpty)
    #expect(store.state.sidebarItems[id: worktree("old").id]?.lifecycle == .idle)

    // Closed, it stays closed at the next check.
    await store.send(.dismissMessage(.init("delete", worktree("old").id)))
    await store.send(.autoDeleteExpiredArchivedWorktrees)
    await store.finish()
    #expect(store.state.messages.isEmpty)
    #expect(looks.value == 1)
    #expect(removals.value == 0)
  }

  @Test(.dependencies) func anExpiredWorktreeGitCannotReadStaysArchived() async {
    let removals = LockIsolated(0)
    let store = makeStore(
      ["old"], archivedDaysAgo: ["old": 10], removals: removals, verdict: { _ in throw CheckFailed() })
    await store.send(.setAutoDeleteArchivedWorktreesAfterDays(.sevenDays))
    await store.receive(\.automaticDeletionKept)
    #expect(store.state.messages.map(\.title) == ["old stays archived"])
    await store.send(.dismissMessage(.init("delete", worktree("old").id)))
    await store.send(.autoDeleteExpiredArchivedWorktrees)
    await store.finish()
    #expect(store.state.messages.isEmpty)
    #expect(removals.value == 0)
  }

  @Test(.dependencies) func anExpiredWorktreeWithoutUnsavedWorkIsDeleted() async {
    let removals = LockIsolated(0)
    let orders = LockIsolated<[DeletionOrder]>([])
    let store = makeStore(
      ["old", "new"], archivedDaysAgo: ["old": 10, "new": 1], removals: removals,
      verdict: { order in
        orders.withValue { $0.append(order) }
        return .proceed(order.worktree, deletesBranch: true, keptBranch: nil)
      })
    await store.send(.setAutoDeleteArchivedWorktreesAfterDays(.sevenDays))
    await store.receive(\.worktreeDeleted)
    #expect(removals.value == 1)
    // Looked at before the delete starts and right before it deletes.
    #expect(orders.value.map(\.worktree.name) == ["old", "old"])
    #expect(orders.value.map(\.isAutomatic) == [true, true])
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func aWorktreeUnarchivedMeanwhileIsNotDeleted() async {
    let removals = LockIsolated(0)
    let store = makeStore(["back"], removals: removals)
    await store.send(
      .deleteSidebarItemConfirmed(
        worktree("back").id, "/tmp/losses-repo", order: DeletionOrder(worktree: worktree("back"), isAutomatic: true)))
    await store.finish()
    await store.skipReceivedActions(strict: false)
    #expect(removals.value == 0)
    #expect(store.state.sidebarItems[id: worktree("back").id]?.lifecycle == .idle)
  }

  /// Such as on a disk that is not plugged in.
  @Test(.dependencies) func anExpiredWorktreeWithoutItsFolderStaysArchived() async {
    let removals = LockIsolated(0)
    let missing = worktree("old", isMissing: true)
    let store = makeStore(
      ["old"], archivedDaysAgo: ["old": 10], removals: removals,
      verdict: { _ in .proceed(missing, deletesBranch: true, keptBranch: nil) })
    await store.send(.setAutoDeleteArchivedWorktreesAfterDays(.sevenDays))
    await store.receive(\.automaticDeletionKept)
    await store.finish()
    #expect(removals.value == 0)
    #expect(store.state.isWorktreeArchived(worktree("old").id))
    #expect(store.state.messages.first?.detail == "Not deleted, its folder is missing")
  }

  @Test(.dependencies) func aFolderTheDeleteScriptRemovedIsNoReasonToStay() async {
    let removals = LockIsolated(0)
    let missing = worktree("login-fix", isMissing: true)
    let store = makeStore(
      ["login-fix"], removals: removals,
      verdict: { _ in .proceed(missing, deletesBranch: true, keptBranch: nil) })
    await store.send(
      .deleteWorktreeApply(
        worktree("login-fix").id, "/tmp/losses-repo",
        DeletionOrder(worktree: worktree("login-fix"), mergedBranch: "login-fix", isAutomatic: true)))
    await store.receive(\.worktreeDeleted)
    #expect(removals.value == 1)
    await store.skipInFlightEffects(strict: false)
  }

  /// What came after the approval was never approved.
  @Test(.dependencies) func anApprovalCountsForOneDeletion() async {
    @Shared(.repositorySettings(Self.root)) var settings
    $settings.withLock { $0.deleteScript = "make clean" }
    let orders = LockIsolated<[DeletionOrder]>([])
    let store = makeStore(
      ["old"], archivedDaysAgo: ["old": 10],
      verdict: { order in
        orders.withValue { $0.append(order) }
        return .unsavedWork(DeletionDetails(changedFiles: .init(["new.swift"])))
      })
    await store.send(.shorterArchivePeriodRequested(.sevenDays))
    await store.receive(\.expiryQuestion.lossesChecked)
    await store.send(.expiryQuestion(.presented(.deleteTapped)))
    await store.receive(\.delegate.archivePeriodAccepted)
    await store.send(.setAutoDeleteArchivedWorktreesAfterDays(.sevenDays))
    await store.receive(\.delegate.runBlockingScript)
    #expect(store.state.deletionOrders[worktree("old").id]?.confirmed != nil)

    // Its tab was closed.
    await store.send(.deleteScriptCompleted(worktreeID: worktree("old").id, exitCode: nil, tabId: nil))
    await store.send(.autoDeleteExpiredArchivedWorktrees)
    await store.receive(\.automaticDeletionKept)
    #expect(orders.value.map(\.isAutomatic) == [true])
    #expect(orders.value.map(\.confirmed) == [nil])
    #expect(store.state.deletionOrders.isEmpty)
    #expect(store.state.isWorktreeArchived(worktree("old").id))
    await store.finish()
  }

  /// Such as after its delete script made files.
  @Test(.dependencies) func aMergedWorktreeWithUnsavedWorkStaysAfterItsScript() async {
    let removals = LockIsolated(0)
    let store = makeStore(["login-fix"], removals: removals, verdict: { _ in .unsavedWork(nil) })
    await store.send(
      .deleteWorktreeApply(
        worktree("login-fix").id, "/tmp/losses-repo",
        DeletionOrder(worktree: worktree("login-fix"), mergedBranch: "login-fix", isAutomatic: true)))
    await store.receive(\.automaticDeletionKept)
    await store.finish()
    #expect(removals.value == 0)
    #expect(store.state.deletionQuestion == nil)
    #expect(store.state.sidebarItems[id: worktree("login-fix").id]?.lifecycle == .idle)
    #expect(store.state.messages.map(\.title) == ["login-fix was merged"])
    #expect(store.state.messages.first?.detail == "Not deleted, it could not be checked for unsaved work")
  }

  private func expectUnknown(_ question: DeletionQuestionFeature.State?) {
    #expect(
      question?.text == "Supacode could not check this worktree. "
        + "Changed files, commits and ignored files in it may be lost.")
    #expect(question?.deleteTitle == "Delete Anyway")
    #expect(question?.canDelete == true)
  }

  private func ask(_ store: TestStoreOf<RepositoriesFeature>, _ names: [String]) async {
    await store.send(.requestDeleteSidebarItems(names.map(target)))
    await store.receive(\.deletionQuestion.lossesChecked)
  }

  private static let root = URL(filePath: "/tmp/losses-repo")
  private static let now = Date(timeIntervalSince1970: 1_000_000)

  private func target(_ name: String) -> RepositoriesFeature.DeleteWorktreeTarget {
    .init(worktreeID: worktree(name).id, repositoryID: "/tmp/losses-repo")
  }

  private func question(about item: DeletionQuestionFeature.Item) -> DeletionQuestionFeature.State {
    DeletionQuestionFeature.State(items: [item])
  }

  private func item(_ name: String, isMissing: Bool) -> DeletionQuestionFeature.Item {
    let worktree = worktree(name, isMissing: isMissing)
    return DeletionQuestionFeature.Item(
      target: .init(
        worktreeID: worktree.id, repositoryID: "/tmp/losses-repo", worktree: worktree, deletesBranch: true),
      worktree: worktree, title: name, status: .missing, agents: [], surfaces: [],
      openPullRequest: nil, isArchived: false)
  }

  private func worktree(_ name: String, isMissing: Bool = false) -> Worktree {
    Worktree(
      id: WorktreeID("/tmp/losses-repo/\(name)"), kind: .git, name: name, detail: "",
      workingDirectory: Self.root.appending(path: name), repositoryRootURL: Self.root, isMissing: isMissing)
  }

  private func makeStore(
    _ names: [String],
    main: Worktree? = nil,
    archivedDaysAgo: [String: Double] = [:],
    removals: LockIsolated<Int> = LockIsolated(0),
    details: @escaping @Sendable (Worktree, [String]) async throws -> DeletionDetails = { worktree, _ in
      DeletionDetails(checkedOutBranch: worktree.name)
    },
    verdict: (@Sendable (DeletionOrder) async throws -> DeletionVerdict)? = nil
  ) -> TestStoreOf<RepositoriesFeature> {
    var state = RepositoriesFeature.State()
    state.repositories = [
      Repository(
        id: "/tmp/losses-repo", rootURL: Self.root, name: "repo",
        worktrees: IdentifiedArray(uniqueElements: (main.map { [$0] } ?? []) + names.map { worktree($0) }))
    ]
    state.$sidebar.withLock { sidebar in
      for (name, days) in archivedDaysAgo {
        sidebar.insert(
          worktree: worktree(name).id, in: "/tmp/losses-repo", bucket: .archived,
          item: .init(archivedAt: Self.now - days * 86400))
      }
    }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = clock
      $0.uuid = .incrementing
      if let verdict { $0.gitClient.deletionVerdict = verdict }
      $0.date = .constant(Self.now)
      $0.gitClient.deletionDetails = details
      $0.gitClient.remoteInfo = { _ in nil }
      $0.gitClient.removeWorktree = { worktree, _ in
        removals.withValue { $0 += 1 }
        return worktree.workingDirectory
      }
    }
    store.exhaustivity = .off
    return store
  }
}

struct GitClientDeletionLossesTests {
  @Test func namesFilesCommitsIgnored() async throws {
    try await withRepository { repo in
      let login = try await repo.addWorktree("login-fix", ["-b", "login-fix"])
      try await repo.commit("pushed", in: login)
      try await repo.git(["push", "origin", "login-fix"], in: login)
      try await repo.commit("local 1", in: login)
      try await repo.commit("local 2", in: login)
      try repo.write(".env", in: login)
      try repo.write("README.md", in: login)
      try repo.write("staged.txt", in: login)
      try await repo.git(["add", "staged.txt"], in: login)
      try repo.write("new/untracked.txt", in: login)
      try repo.write("build.log", in: login)

      let files = DeletionDetails.Names(["README.md", "new/untracked.txt", "staged.txt"])
      // Secrets lead, whatever the alphabet says.
      let ignored = DeletionDetails.Names([".env", "build.log"])
      #expect(
        try await repo.details(login, deletedBranches: ["login-fix"])
          == DeletionDetails(
            changedFiles: files, unpushedCommits: .init(["local 2", "local 1"]), ignored: ignored,
            checkedOutBranch: "login-fix"))
      // The branch stays, and its commits with it.
      #expect(
        try await repo.details(login, deletedBranches: [])
          == DeletionDetails(
            changedFiles: files, ignored: ignored, checkedOutBranch: "login-fix", commitsKeptOn: "login-fix"))
    }
  }

  @Test func countsASharedCommitOnlyWhenEveryBranchHoldingItGoes() async throws {
    try await withRepository { repo in
      let first = try await repo.addWorktree("first", ["-b", "first"])
      try await repo.commit("shared", in: first)
      let second = try await repo.addWorktree("second", ["-b", "second", "first"])

      #expect(try await repo.details(first, deletedBranches: ["first"]).unpushedCommits.count == 0)
      for worktree in [first, second] {
        #expect(
          try await repo.details(worktree, deletedBranches: ["first", "second"]).unpushedCommits
            == .init(["shared"]))
      }
    }
  }

  @Test func countsCommitsOnADetachedHead() async throws {
    try await withRepository { repo in
      let probe = try await repo.addWorktree("probe", ["--detach"], isAttached: false)
      #expect(try await repo.details(probe, deletedBranches: []) == DeletionDetails())
      try await repo.commit("detached", in: probe)
      #expect(
        try await repo.details(probe, deletedBranches: [])
          == DeletionDetails(unpushedCommits: .init(["detached"])))
    }
  }

  @Test func keepsTheBranchADetachedWorktreeIsNamedAfter() async throws {
    try await withRepository { repo in
      let topic = try await repo.addWorktree("topic", ["-b", "topic"])
      try await repo.commit("on the branch", in: topic)
      try await repo.git(["checkout", "--detach"], in: topic)
      let detached = repo.worktree("topic", isAttached: false)

      #expect(
        try await repo.details(detached, deletedBranches: []) == DeletionDetails(commitsKeptOn: "topic"))
    }
  }

  @Test func leavesOutCommitsATagHolds() async throws {
    try await withRepository { repo in
      let release = try await repo.addWorktree("release", ["-b", "release"])
      try await repo.commit("tagged", in: release)
      try await repo.git(["tag", "v1"], in: release)
      try await repo.commit("after the tag", in: release)

      #expect(
        try await repo.details(release, deletedBranches: ["release"]).unpushedCommits == .init(["after the tag"]))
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

      let details = try await repo.details(vendor, deletedBranches: [])
      #expect(details.changedFiles == .init(["lib"]))
      #expect(details.hasUncheckedSubmodules)
    }
  }

  @Test func countsTheBranchOfAMissingWorktree() async throws {
    try await withRepository { repo in
      let gone = try await repo.addWorktree("gone", ["-b", "gone"])
      try await repo.commit("only here", in: gone)
      try FileManager.default.removeItem(at: gone.workingDirectory)

      #expect(
        try await repo.details(repo.worktree("gone", isMissing: true), deletedBranches: ["gone"])
          == DeletionDetails(unpushedCommits: .init(["only here"]), checkedOutBranch: "gone"))
    }
  }

  @Test func throwsWhenAWorktreeCannotBeRead() async throws {
    try await withRepository { repo in
      let unreadable = repo.worktree("never-created", isAttached: false)
      await #expect(throws: GitClientError.self) {
        try await repo.details(unreadable, deletedBranches: [])
      }
    }
  }

  @Test func reportsTheBranchThatIsReallyCheckedOut() async throws {
    try await withRepository { repo in
      let topic = try await repo.addWorktree("topic", ["-b", "topic"])
      try await repo.commit("on topic", in: topic)
      try await repo.git(["checkout", "-b", "spike", "main"], in: topic)

      #expect(
        try await repo.details(topic, deletedBranches: ["topic"]) == DeletionDetails(checkedOutBranch: "spike"))
    }
  }

  @Test func namesWhatKeepsCommitsNoRemoteHas() async throws {
    try await withRepository { repo in
      let topic = try await repo.addWorktree("topic", ["-b", "topic"])
      #expect(try await repo.details(topic, deletedBranches: ["topic"]).commitsKeptOn == nil)
      try await repo.commit("local", in: topic)
      try await repo.git(["tag", "v1"], in: topic)
      #expect(try await repo.details(topic, deletedBranches: ["topic"]).commitsKeptOn == "the tag v1")
      try await repo.git(["branch", "backup"], in: topic)
      #expect(try await repo.details(topic, deletedBranches: ["topic"]).commitsKeptOn == "backup")
      try await repo.git(["push", "origin", "topic"], in: topic)
      #expect(try await repo.details(topic, deletedBranches: ["topic"]).commitsKeptOn == nil)
    }
  }

  @Test func listsAreCutButCountedInFull() async throws {
    try await withRepository { repo in
      let topic = try await repo.addWorktree("topic", ["-b", "topic"])
      // A commit without a subject still counts.
      try await repo.git(["commit", "--allow-empty", "--allow-empty-message", "-m", ""], in: topic)
      for index in 1...9 { try await repo.commit("local \(index)", in: topic) }

      let commits = try await GitClient().deletionDetails(of: topic, deletedBranches: ["topic"]).unpushedCommits
      #expect(commits.count == 10)
      #expect(commits.names.first == "local 9")
      #expect(commits.names.count == DeletionDetails.Names.limit)
    }
  }

  // MARK: - The gate

  @Test func gateLetsTheConfirmedDeletionThrough() async throws {
    try await withRepository { repo in
      let topic = try await repo.addWorktree("topic", ["-b", "topic"])
      try await repo.commit("local", in: topic)
      try repo.write("new.txt", in: topic)
      let order = try await repo.order(topic)
      #expect(
        try await GitClient().deletionVerdict(for: order)
          == .proceed(topic, deletesBranch: true, keptBranch: nil))
    }
  }

  @Test func gateRefusesAReplacedFolder() async throws {
    try await withRepository { repo in
      let topic = try await repo.addWorktree("topic", ["-b", "topic"])
      let other = try await repo.addWorktree("other", ["-b", "other"])
      let order = try await repo.order(topic)
      try FileManager.default.removeItem(at: topic.workingDirectory)
      try FileManager.default.moveItem(at: other.workingDirectory, to: topic.workingDirectory)
      await expectRefusal(of: order, naming: "is not this worktree")

      try FileManager.default.removeItem(at: topic.workingDirectory)
      try repo.write("notes.txt", in: topic)
      await expectRefusal(of: order, naming: "is not this worktree")
    }
  }

  @Test func gateRefusesAMissingFolderThatIsBack() async throws {
    try await withRepository { repo in
      let topic = try await repo.addWorktree("topic", ["-b", "topic"])
      try FileManager.default.removeItem(at: topic.workingDirectory)
      let order = try await repo.order(repo.worktree("topic", isMissing: true))
      #expect(
        try await GitClient().deletionVerdict(for: order)
          == .proceed(order.worktree, deletesBranch: true, keptBranch: nil))
      try repo.write("notes.txt", in: topic)
      await expectRefusal(of: order, naming: "was missing")
    }
  }

  @Test func gateRefusesAFolderHoldingAnotherWorktree() async throws {
    try await withRepository { repo in
      let topic = try await repo.addWorktree("topic", ["-b", "topic"])
      let order = try await repo.order(topic)
      let nested = try await repo.addWorktree("topic/.claude/worktrees/agent", ["-b", "agent"])
      for order in [order, DeletionOrder(worktree: topic)] {
        await expectRefusal(of: order, naming: "/topic/.claude/worktrees/agent lies inside")
      }
      // Without its `.git` file git calls it prunable, but its files are still there.
      try repo.write("notes.txt", in: nested)
      try FileManager.default.removeItem(at: nested.workingDirectory.appending(path: ".git"))
      await expectRefusal(
        of: DeletionOrder(worktree: topic), naming: "/topic/.claude/worktrees/agent lies inside")
      // A folder that only starts with the same name is no part of it.
      try FileManager.default.removeItem(at: nested.workingDirectory)
      try FileManager.default.removeItem(at: topic.workingDirectory.appending(path: ".claude"))
      _ = try await repo.addWorktree("topic-2", ["-b", "topic-2"])
      #expect(
        try await GitClient().deletionVerdict(for: order)
          == .proceed(topic, deletesBranch: true, keptBranch: nil))
    }
  }

  @Test func gateKeepsABranchWhoseTipMoved() async throws {
    try await withRepository { repo in
      let topic = try await repo.addWorktree("topic", ["-b", "topic"])
      let order = try await repo.order(topic)
      try await repo.commit("made by the script", in: topic)
      #expect(
        try await GitClient().deletionVerdict(for: order)
          == .proceed(topic, deletesBranch: false, keptBranch: "topic"))

      _ = try await GitClient().removeWorktree(topic, deleteBranch: false)
      let left = try await repo.details(repo.worktree("topic", isMissing: true), deletedBranches: ["topic"])
      #expect(left.unpushedCommits.names == ["made by the script"])
    }
  }

  @Test func gateAsksAgainForACommitNoBranchKeeps() async throws {
    try await withRepository { repo in
      let probe = try await repo.addWorktree("probe", ["--detach"], isAttached: false)
      let order = try await repo.order(probe)
      try await repo.commit("made by the script", in: probe)
      #expect(try await GitClient().deletionVerdict(for: order) == .moreLosses)
    }
  }

  /// The question shows eight names, and the number stays the same.
  @Test func gateAsksAgainWhenTheNinthFileIsAnother() async throws {
    try await withRepository { repo in
      let topic = try await repo.addWorktree("topic", ["-b", "topic"])
      for index in 1...9 { try repo.write("file\(index)", in: topic) }
      let order = try await repo.order(topic)
      try FileManager.default.removeItem(at: topic.workingDirectory.appending(path: "file9"))
      try repo.write("file9-other", in: topic)
      #expect(try await GitClient().deletionVerdict(for: order) == .moreLosses)
    }
  }

  @Test func gateKeepsABranchThatIsNotCheckedOut() async throws {
    try await withRepository { repo in
      let topic = try await repo.addWorktree("topic", ["-b", "topic"])
      try await repo.git(["checkout", "-b", "spike"], in: topic)
      // Nobody was asked, so nobody knows yet that the branch stays.
      #expect(
        try await GitClient().deletionVerdict(for: DeletionOrder(worktree: topic))
          == .proceed(topic, deletesBranch: false, keptBranch: "topic"))
      #expect(
        try await GitClient().deletionVerdict(for: DeletionOrder(worktree: topic, mergedBranch: "topic"))
          == .otherBranch)
      try await repo.git(["checkout", "topic"], in: topic)
      #expect(
        try await GitClient().deletionVerdict(for: DeletionOrder(worktree: topic, mergedBranch: "topic"))
          == .proceed(topic, deletesBranch: true, keptBranch: nil))
    }
  }

  @Test func gateAcceptsAFolderItsScriptRemoved() async throws {
    try await withRepository { repo in
      let topic = try await repo.addWorktree("topic", ["-b", "topic"])
      let order = try await repo.order(topic)
      try FileManager.default.removeItem(at: topic.workingDirectory)
      #expect(
        try await GitClient().deletionVerdict(for: order)
          == .proceed(repo.worktree("topic", isMissing: true), deletesBranch: true, keptBranch: nil))
    }
  }

  // MARK: - The automatic delete

  @Test func automaticDeletionTakesAMergedWorktree() async throws {
    try await withRepository { repo in
      let topic = try await repo.addWorktree("topic", ["-b", "topic"])
      try await repo.commit("work", in: topic)
      try await repo.git(["push", "origin", "topic"], in: topic)
      // Ignored files do not stop it.
      try repo.write(".env", in: topic)
      try repo.write("build.log", in: topic)
      let order = try await repo.automaticOrder(topic, mergedBranch: "topic")
      let deleted = DeletionVerdict.proceed(topic, deletesBranch: true, keptBranch: nil)
      #expect(try await GitClient().deletionVerdict(for: order) == deleted)

      // Squashed, and its branch deleted on the remote: only the merged pull request still knows its commits.
      try await repo.commit("work, squashed", in: repo.worktree("main"))
      try await repo.git(["push", "origin", "main"], in: repo.worktree("main"))
      try await repo.git(["push", "origin", "--delete", "topic"], in: topic)
      #expect(try await GitClient().deletionVerdict(for: order) == deleted)
    }
  }

  @Test(arguments: ["README.md", "new/untracked.txt"])
  func automaticDeletionKeepsUncommittedChanges(file: String) async throws {
    try await withRepository { repo in
      let topic = try await repo.addWorktree("topic", ["-b", "topic"])
      try repo.write(file, in: topic)
      for mergedBranch in ["topic", nil] {
        let order = try await repo.automaticOrder(topic, mergedBranch: mergedBranch)
        let work = try await repo.unsavedWork(order)
        #expect(work?.changedFiles == .init([file]))
        #expect(work?.unpushedCommits.count == 0)
      }
    }
  }

  @Test func automaticDeletionKeepsCommitsAfterTheMergedOne() async throws {
    try await withRepository { repo in
      let topic = try await repo.addWorktree("topic", ["-b", "topic"])
      try await repo.commit("merged", in: topic)
      var order = try await repo.automaticOrder(topic, mergedBranch: "topic")
      try await repo.commit("after the merge", in: topic)
      #expect(try await repo.unsavedWork(order)?.unpushedCommits.count == 1)
      // A merged commit that was never fetched proves nothing.
      order.mergedCommit = String(repeating: "1", count: 40)
      #expect(try await repo.unsavedWork(order)?.unpushedCommits.count == 2)
      // The branch stays, and its commits with it.
      order.deletesBranch = false
      #expect(
        try await GitClient().deletionVerdict(for: order) == .proceed(topic, deletesBranch: false, keptBranch: nil))
    }
  }

  /// Both can expire, and then neither branch keeps the commit for the other.
  @Test func automaticDeletionKeepsACommitTwoLocalBranchesShare() async throws {
    try await withRepository { repo in
      let first = try await repo.addWorktree("first", ["-b", "first"])
      try await repo.commit("shared", in: first)
      let second = try await repo.addWorktree("second", ["-b", "second", "first"])
      for worktree in [first, second] {
        let order = try await repo.automaticOrder(worktree, mergedBranch: nil)
        #expect(try await repo.unsavedWork(order)?.unpushedCommits.count == 1)
      }

      // Without a remote, what the main worktree has checked out is safe.
      try await repo.git(["merge", "--ff-only", "first"], in: repo.worktree("main"))
      try await repo.git(["remote", "remove", "origin"], in: first)
      for worktree in [first, second] {
        let order = try await repo.automaticOrder(worktree, mergedBranch: nil)
        #expect(
          try await GitClient().deletionVerdict(for: order) == .proceed(worktree, deletesBranch: true, keptBranch: nil))
      }
    }
  }

  /// The HEAD of a bare repository can be the very branch that goes.
  @Test func automaticDeletionKeepsTheBranchABareRepositoryNames() async throws {
    try await withRepository { repo in
      let bare = repo.worktree("origin.git")
      try await repo.git(["worktree", "add", "../trunk", "main"], in: bare)
      try await repo.git(["branch", "-m", "main", "trunk"], in: bare)
      try await repo.git(["symbolic-ref", "HEAD", "refs/heads/trunk"], in: bare)
      let trunk = Worktree(
        location: .local(workingDirectory: repo.base.appending(path: "trunk"), repositoryRoot: bare.workingDirectory),
        kind: .git, name: "trunk", detail: "")
      let work = try await repo.unsavedWork(DeletionOrder(worktree: trunk, isAutomatic: true))
      #expect(work?.unpushedCommits.count == 1)
    }
  }

  @Test func automaticDeletionKeepsWhatGitCannotRead() async throws {
    try await withRepository { repo in
      let topic = try await repo.addWorktree("topic", ["-b", "topic"])
      let order = try await repo.automaticOrder(topic, mergedBranch: "topic")
      try "broken".write(
        to: repo.base.appending(path: "main/.git/worktrees/topic/index"), atomically: true, encoding: .utf8)
      #expect(try await GitClient().deletionVerdict(for: order) == .unsavedWork(nil))
    }
  }

  @Test func automaticDeletionKeepsCommitsOnlyASubmoduleHas() async throws {
    try await withRepository { repo in
      let vendor = try await repo.addWorktree("vendor", ["-b", "vendor"])
      let origin = repo.base.appending(path: "origin.git").path(percentEncoded: false)
      try await repo.git(
        ["-c", "protocol.file.allow=always", "submodule", "add", "-b", "main", origin, "lib"], in: vendor)
      try await repo.commit("add lib", in: vendor)
      let clean = try await repo.automaticOrder(vendor, mergedBranch: "vendor")
      #expect(
        try await GitClient().deletionVerdict(for: clean) == .proceed(vendor, deletesBranch: true, keptBranch: nil))

      // Merged with a commit of the submodule nobody pushed.
      try await repo.commit("only here", in: repo.worktree("vendor/lib"))
      // A tag there goes with the submodule.
      try await repo.git(["tag", "local"], in: repo.worktree("vendor/lib"))
      try await repo.git(["add", "lib"], in: vendor)
      try await repo.commit("move lib", in: vendor)
      let work = try await repo.unsavedWork(try await repo.automaticOrder(vendor, mergedBranch: "vendor"))
      #expect(work?.isEmpty == true)
      #expect(work?.hasUncheckedSubmodules == true)
    }
  }

  private func expectRefusal(of order: DeletionOrder, naming reason: String) async {
    do {
      let verdict = try await GitClient().deletionVerdict(for: order)
      Issue.record("Not refused: \(verdict)")
    } catch {
      #expect(error.localizedDescription.hasPrefix("Nothing was deleted: "))
      #expect(error.localizedDescription.contains(reason))
    }
  }

  private func withRepository(_ body: (LossesRepository) async throws -> Void) async throws {
    let base = FileManager.default.temporaryDirectory.appending(path: "supacode-losses-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: base) }
    let repo = LossesRepository(base: base)
    let main = repo.worktree("main")
    try FileManager.default.createDirectory(at: main.workingDirectory, withIntermediateDirectories: true)
    try await repo.git(["init", "-b", "main"], in: main)
    try "*.log\n.env\n"
      .write(to: main.workingDirectory.appending(path: ".gitignore"), atomically: true, encoding: .utf8)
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

  /// Without the commit ids, which differ on every run.
  func details(_ worktree: Worktree, deletedBranches: [String]) async throws -> DeletionDetails {
    var details = try await GitClient().deletionDetails(of: worktree, deletedBranches: deletedBranches)
    #expect(details.commit?.count == 40)
    details.commit = nil
    details.unpushedCommits = .init(details.unpushedCommits.names)
    return details
  }

  /// The deletion as the question confirms it now, with the branch.
  func order(_ worktree: Worktree) async throws -> DeletionOrder {
    let branches = worktree.isAttached ? [worktree.name] : []
    return DeletionOrder(
      worktree: worktree,
      confirmed: try await GitClient().deletionDetails(of: worktree, deletedBranches: branches))
  }

  /// What the app orders by itself; the merged pull request ended with the commit that is checked out now.
  func automaticOrder(_ worktree: Worktree, mergedBranch: String?) async throws -> DeletionOrder {
    let commit = try await GitClient().deletionDetails(of: worktree, deletedBranches: []).commit
    return DeletionOrder(
      worktree: worktree, mergedBranch: mergedBranch, mergedCommit: mergedBranch == nil ? nil : commit,
      isAutomatic: true)
  }

  /// `nil` where the deletion goes ahead, or git could not read it.
  func unsavedWork(_ order: DeletionOrder) async throws -> DeletionDetails? {
    guard case .unsavedWork(let work) = try await GitClient().deletionVerdict(for: order) else { return nil }
    return work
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
