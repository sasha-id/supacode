import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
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
    let store = TestStore(initialState: state) { RepositoriesFeature() }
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
    #expect(store.state.messages.first?.subject == "in fox")
    #expect(store.state.messages.first?.action == .showTab(worktree("fox").id, nil))
    #expect(failure("fox", in: store)?.scriptID == Self.script.id)
    #expect(!store.state.isShowingDialog)

    // The open worktree already shows it in its tab.
    await fail("owl", in: store)
    #expect(store.state.messages.count == 2)
    #expect(failure("owl", in: store) == nil)
  }

  @Test(.dependencies) func threeFailuresBecomeOne() async {
    let store = makeStore(["owl", "fox", "elk", "bat"])
    await fail("owl", in: store)
    await fail("fox", in: store)
    #expect(store.state.messages.count == 2)

    await fail("elk", in: store)
    #expect(store.state.messages.map(\.title) == ["3 worktrees failed"])
    #expect(store.state.messages.first?.detail == "In 3 repositories")
    #expect(store.state.messages.first?.action == .showFailed)

    await fail("bat", in: store)
    #expect(store.state.messages.map(\.title) == ["4 worktrees failed"])
    #expect(failure("owl", in: store) != nil)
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
      .fileExplorer(.delegate(.failed(.failure("Couldn't update \"a.txt\"", detail: nil)))),
      .showMessage(.failure("#318 was not merged", detail: "A review is missing.", action: .showWorktree(owl))),
      .showMessage(.failure("Upload failed", id: SidebarMessage.imageUploadID)),
    ]
    for action in actions { await store.send(action) }
    #expect(store.state.messages.count == actions.count)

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

  @Test(.dependencies) func aNewCommandKeepsTheUnreadFailure() async {
    let store = makeStore([])
    await store.send(.showMessage(.failure("No pull request found")))
    await store.send(.showMessage(.progress("Checking…")))
    #expect(store.state.messages.map(\.title) == ["Checking…", "No pull request found"])

    // The same failure again is told once.
    await store.send(.showMessage(.failure("No pull request found")))
    #expect(store.state.messages == [.failure("No pull request found")])
  }
}
