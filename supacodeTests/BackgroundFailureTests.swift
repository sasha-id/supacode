import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import OrderedCollections
import SupacodeSettingsShared
import Testing

@testable import supacode

@MainActor
@Suite(.dependency(\.date, .constant(Date(timeIntervalSince1970: 0))))
struct BackgroundFailureTests: RepositoriesFeatureTestSupport {
  private static let script = ScriptDefinition(kind: .test, name: "Tests", command: "npm test")

  private func worktree(_ name: String) -> Worktree {
    makeWorktree(id: "/tmp/\(name)/\(name)", name: name, repoRoot: "/tmp/\(name)")
  }

  /// One repository for each name; `open` is on the screen.
  private func makeStore(_ names: [String], open: String? = nil) -> TestStoreOf<RepositoriesFeature> {
    var state = makeState(repositories: names.map { makeRepository(id: "/tmp/\($0)", worktrees: [worktree($0)]) })
    state.selection = open.map { .worktree(worktree($0).id) }
    state.reconcileSidebarForTesting()
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.gitClient.worktrees = { _ in [] }
    }
    store.exhaustivity = .off
    return store
  }

  private func fail(_ name: String, in store: TestStoreOf<RepositoriesFeature>) async {
    await store.send(
      .scriptCompleted(worktreeID: worktree(name).id, kind: .script(Self.script), exitCode: 1, tabId: nil))
    await store.receive(\.showMessage)
  }

  private func failure(_ name: String, in store: TestStoreOf<RepositoriesFeature>) -> RowFailure? {
    store.state.sidebarItems[id: worktree(name).id]?.failure
  }

  @Test(.dependencies) func scriptFailureElsewhereIsAMessage() async {
    let store = makeStore(["owl", "fox"], open: "owl")
    await fail("fox", in: store)

    #expect(store.state.messages.map(\.kind) == [.failure])
    #expect(store.state.messages.first?.subject == .init("fox"))
    #expect(store.state.messages.first?.action == .showTab(worktree("fox").id, nil))
    #expect(failure("fox", in: store)?.scriptID == Self.script.id)
    #expect(!store.state.isShowingDialog)

    // The open worktree already shows it in its tab.
    await fail("owl", in: store)
    #expect(store.state.messages.count == 2)
    #expect(failure("owl", in: store) == nil)

    // The same script again, in a new tab: its latest result.
    let tabID = TabID()
    await store.send(
      .scriptCompleted(worktreeID: worktree("fox").id, kind: .script(Self.script), exitCode: 2, tabId: tabID))
    await store.receive(\.showMessage)
    #expect(store.state.messages.map(\.action).contains(.showTab(worktree("fox").id, tabID)))
    #expect(store.state.messages.count == 2)
  }

  @Test(.dependencies) func threeFailuresBecomeOne() async {
    let store = makeStore(["owl", "fox", "elk", "bat"])
    await fail("owl", in: store)
    await fail("fox", in: store)
    #expect(store.state.messages.count == 2)

    await fail("elk", in: store)
    #expect(store.state.shownMessages.map(\.title) == ["3 worktrees failed"])
    #expect(store.state.shownMessages.first?.detail == "In 3 repositories")
    #expect(store.state.shownMessages.first?.action == .showFailed)

    await fail("bat", in: store)
    #expect(store.state.shownMessages.map(\.title) == ["4 worktrees failed"])
    #expect(failure("owl", in: store) != nil)

    // A run that ends well takes its failure away, and so does deleting the worktree.
    await store.send(
      .scriptCompleted(worktreeID: worktree("bat").id, kind: .script(Self.script), exitCode: 0, tabId: nil))
    #expect(store.state.shownMessages.map(\.title) == ["3 worktrees failed"])
    await store.send(
      .worktreeDeleted(worktree("elk").id, repositoryID: "/tmp/elk", selectionWasRemoved: false, nextSelection: nil))
    #expect(store.state.shownMessages.map(\.title) == ["Tests failed", "Tests failed"])
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func showInListLeavesTheNotifications() async {
    let store = makeStore(["owl", "fox", "elk"])
    for name in ["owl", "fox", "elk"] { await fail(name, in: store) }
    await store.send(.toggleNotificationsPane)
    await store.send(.messageActionTapped(SidebarMessage.failedWorktreesID))
    await store.receive(\.setStatusFilter)
    #expect(store.state.statusFilter == .failed)
    #expect(store.state.sidebarPane == .worktrees)
    #expect(store.state.messages.isEmpty)
  }

  @Test(.dependencies, arguments: [true, false]) func showStaysHereWhenTheWorktreeIsGone(isArchived: Bool) async {
    let store = makeStore(["owl", "fox"], open: "owl")
    let fox = worktree("fox").id
    await fail("fox", in: store)
    if isArchived {
      await store.send(.archiveWorktreeCommit(fox, "/tmp/fox"))
    } else {
      // Gone without a word from here, so its message is still there.
      await store.send(.repositoriesLoaded([], failures: [], roots: [], animated: false))
    }
    let selection = store.state.selection

    let messageID = SidebarMessage.ID("script \(Self.script.id.uuidString)", fox)
    await store.send(.messageActionTapped(messageID))
    #expect(store.state.selection == selection)
    #expect(
      store.state.messages[id: messageID]?.detail
        == (isArchived ? "This worktree is archived." : "This worktree is not in the sidebar now."))
    #expect(store.state.messages[id: messageID]?.action == nil)
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func aMessageNamesTheRepositoryOnlyWhereTheNameStandsTwice() {
    var state = makeState(
      repositories: ["owl", "fox"].map { repository in
        let root = "/tmp/\(repository)"
        return makeRepository(
          id: root, name: repository,
          worktrees: ["main", repository].map { makeWorktree(id: "\(root)/\($0)", name: $0, repoRoot: root) })
      })
    state.reconcileSidebarForTesting()
    #expect(state.place(of: "/tmp/fox/fox") == .init("fox"))
    #expect(state.place(of: "/tmp/fox/main") == .init("main", in: "fox"))

    // As its row calls it.
    state.sidebarItems[id: "/tmp/fox/main"]?.customTitle = "Trunk"
    #expect(state.place(of: "/tmp/fox/main") == .init("Trunk"))
    #expect(state.place(of: "/tmp/gone") == nil)
  }

  @Test(.dependencies) func theTestScriptIsPlural() async {
    let store = makeStore(["owl", "fox"], open: "owl")
    for (kind, name) in [(ScriptKind.test, ""), (.test, "Unit"), (.lint, "")] {
      let script = ScriptDefinition(kind: kind, name: name, command: "make")
      await store.send(
        .scriptCompleted(worktreeID: worktree("fox").id, kind: .script(script), exitCode: 1, tabId: nil))
      await store.receive(\.showMessage)
    }
    #expect(store.state.messages.map(\.title) == ["Tests failed", "Unit failed", "Lint failed"])
  }

  @Test(.dependencies) func showSaysThatTheOutputTabWasClosed() async {
    let store = makeStore(["owl", "fox"], open: "owl")
    store.dependencies.terminalClient.tabExists = { _, _ in false }
    let fox = worktree("fox").id
    await store.send(.scriptCompleted(worktreeID: fox, kind: .script(Self.script), exitCode: 1, tabId: TabID()))
    await store.receive(\.showMessage)

    let messageID = SidebarMessage.ID("script \(Self.script.id.uuidString)", fox)
    await store.send(.messageActionTapped(messageID))
    await store.receive(\.selectWorktree)
    #expect(store.state.selectedWorktreeID == fox)
    #expect(store.state.messages[id: messageID]?.detail == "Its output tab was closed.")

    // There is no tab left to look for.
    await store.send(.messageActionTapped(messageID))
    await store.receive(\.dismissMessage)
    #expect(store.state.messages.isEmpty)
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func theFailedNumberAlwaysLeadsSomewhere() async {
    let store = makeStore(["owl", "fox"], open: "owl")
    #expect(store.state.attentionTarget(isSidebarHidden: true) == .agent)
    await fail("fox", in: store)
    #expect(store.state.attentionTarget(isSidebarHidden: true) == .messages)

    // Its message is closed, and a script is no agent to go to.
    for message in store.state.messages { await store.send(.dismissMessage(message.id)) }
    #expect(store.state.attentionTarget(isSidebarHidden: true) == .failedList)
    #expect(store.state.attentionTarget(isSidebarHidden: false) == .failedList)
  }

  @Test(.dependencies) func aFailedMergeMarksItsRowUntilItIsTriedAgain() async {
    let store = makeStore(["owl", "fox"], open: "owl")
    let messageID = SidebarMessage.ID("merge", worktree("fox").id)
    await store.send(ForgeDispatch.failure("#12 was not merged", "A review is missing.", id: messageID))
    await store.receive(\.sidebarItems)
    #expect(failure("fox", in: store)?.title == "#12 was not merged")
    #expect(store.state.messages.first?.subject == .init("fox"))

    await store.send(.showMessage(.progress("Merging pull request…", id: messageID)))
    await store.receive(\.sidebarItems)
    #expect(failure("fox", in: store) == nil)
    #expect(store.state.messages.count == 2)

    await store.send(.showMessage(.success("Pull request merged", id: messageID)))
    #expect(store.state.messages.map(\.title) == ["Pull request merged"])
    #expect(store.state.messages.first?.subject == .init("fox"))

    // Its title names it.
    await store.send(.showMessage(.success("fox is back", id: .init("unarchive", worktree("fox").id))))
    #expect(store.state.messages.last?.subject == nil)
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func openingTheRowClearsIt() async {
    let store = makeStore(["owl", "fox"], open: "owl")
    await fail("fox", in: store)

    await store.send(.selectWorktree(worktree("fox").id))
    await store.receive(\.sidebarItems)
    #expect(failure("fox", in: store) == nil)
  }

  @Test(.dependencies) func openingTheRowKeepsWhatCanBeTriedAgain() async {
    let store = makeStore(["owl", "fox"], open: "owl")
    let kept = RowFailure(title: "Not deleted", since: Date(timeIntervalSince1970: 0), retry: .delete)
    await store.send(.sidebarItems(.element(id: worktree("fox").id, action: .failureChanged(kept))))

    await store.send(.selectWorktree(worktree("fox").id))
    await store.receive(\.delegate.selectedWorktreeChanged)
    #expect(failure("fox", in: store) == kept)
  }

  @Test(.dependencies) func newRunClearsOldFailure() async {
    let store = makeStore(["owl", "fox"], open: "owl")
    await fail("fox", in: store)

    // Another script of the same worktree says nothing about this one.
    await run(UUID(), in: "fox", store)
    #expect(failure("fox", in: store) != nil)

    await run(Self.script.id, in: "fox", store)
    await store.receive(\.sidebarItems)
    #expect(failure("fox", in: store) == nil)
  }

  private func run(_ scriptID: UUID, in name: String, _ store: TestStoreOf<RepositoriesFeature>) async {
    let projection = WorktreeRowProjection(
      surfaceIDs: [], isProgressBusy: false, hasUnseenNotifications: false, notifications: [],
      runningScripts: [.init(id: scriptID, tint: .green)])
    await store.send(.sidebarItems(.element(id: worktree(name).id, action: .terminalProjectionChanged(projection))))
  }

  @Test(.dependencies) func everyBackgroundFailureKeepsItsOwnMessage() async {
    let store = makeStore(["owl", "fox"])
    let owl = worktree("owl").id
    let actions: [RepositoriesFeature.Action] = [
      .deleteWorktreeFailed("The folder is locked.", worktreeID: owl),
      .deleteWorktreeFailed("The folder is locked.", worktreeID: worktree("fox").id),
      .archiveWorktreeCommit("/tmp/owl/gone", RepositoryID("/tmp/owl")),
      .fileExplorer(.delegate(.failed(.failure("Couldn't update \"a.txt\"", action: .showWorktree(owl))))),
      .fileExplorer(
        .delegate(.failed(.failure("Couldn't update \"a.txt\"", action: .showWorktree(worktree("fox").id))))),
      .showMessage(.failure("#318 was not merged", detail: "A review is missing.", action: .showWorktree(owl))),
      .showMessage(.failure("Upload failed", id: SidebarMessage.imageUploadID)),
    ]
    for action in actions { await store.send(action) }
    #expect(store.state.messages.count == actions.count)
    #expect(
      store.state.messages.filter { $0.title.hasPrefix("Couldn't") }.map(\.subject) == [
        .init("owl"), .init("fox"),
      ])

    // The same one again is told once.
    await store.send(actions[0])
    #expect(store.state.messages.count == actions.count)
  }

  @Test(.dependencies) func aHiddenSidebarCountsEveryFailureOnce() async {
    let store = makeStore(["owl", "fox"], open: "owl")
    await fail("fox", in: store)
    #expect(store.state.statusCountsWithMessages[.failed] == 1)

    // Without a row that is marked.
    await fail("owl", in: store)
    await store.send(.createRandomWorktreeInRepository("/tmp/gone"))
    #expect(store.state.statusCounts[.failed] == 1)
    #expect(store.state.statusCountsWithMessages[.failed] == 3)

    // Opening the row ends its mark; its message is still unread.
    await store.send(.selectWorktree(worktree("fox").id))
    await store.receive(\.sidebarItems)
    #expect(store.state.statusCounts[.failed] == 0)
    #expect(store.state.statusCountsWithMessages[.failed] == 3)
  }

  @Test(.dependencies) func aFailedDeletionStaysOnTheRow() async {
    let store = makeStore(["owl"])
    await store.send(.sidebarItems(.element(id: worktree("owl").id, action: .lifecycleChanged(.deleting))))
    await store.send(.deleteWorktreeFailed("The folder is locked.", worktreeID: worktree("owl").id))
    await store.receive(\.sidebarItems)

    #expect(failure("owl", in: store)?.retry == .delete)
    #expect(failure("owl", in: store)?.firstLine == "Not deleted: The folder is locked.")
    #expect(store.state.sidebarItems[id: worktree("owl").id]?.activity.status == .failed)
  }

  @Test(.dependencies) func checkingAnotherPullRequestKeepsTheUnreadFailure() async {
    let store = makeStore(["owl", "fox"], open: "fox")
    let ids = ["owl", "fox"].map { SidebarMessage.ID("check pull request", worktree($0).id) }
    await store.send(.pullRequestOpenFetchFailed(worktreeID: worktree("owl").id, hasRemote: true))
    await store.receive(\.showMessage)

    await store.send(.showMessage(.progress("Checking for pull request…", id: ids[1])))
    #expect(store.state.messages.ids == [ids[0], ids[1].running])
    // A late answer takes only its own progress away.
    await store.send(
      .pullRequestOpenFetchLoaded(worktreeID: worktree("fox").id, branch: "renamed", pullRequest: nil))
    await store.receive(\.dismissMessage)
    #expect(store.state.messages.ids == [ids[0]])
  }
}
