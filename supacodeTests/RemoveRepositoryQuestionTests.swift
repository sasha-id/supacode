import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import Sharing
import SwiftUI
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct RemoveRepositoryQuestionTests: RepositoriesFeatureTestSupport {
  private static let root = "/tmp/remove-question"

  private func makeStore(_ statuses: [ActivityStatus], isFolder: Bool = false) -> TestStoreOf<RepositoriesFeature> {
    let names = ["main", "owl", "fox"].prefix(isFolder ? 1 : 3)
    let worktrees = names.map { name in
      makeWorktree(id: isFolder || name == "main" ? Self.root : "\(Self.root)/\(name)", name: name, repoRoot: Self.root)
    }
    let repository = Repository(
      id: RepositoryID(Self.root), rootURL: URL(fileURLWithPath: Self.root), name: "ledger-api",
      worktrees: IdentifiedArray(uniqueElements: worktrees), isGitRepository: !isFolder)
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    for (worktree, status) in zip(worktrees, statuses) { add(status, to: worktree.id, &state) }
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.repositoryPersistence.loadRoots = { [] }
      $0.repositoryPersistence.saveRoots = { _ in }
      $0.repositoryPersistence.pruneRepositoryConfigs = { _ in }
    }
    store.exhaustivity = .off(showSkippedAssertions: false)
    return store
  }

  private func add(_ status: ActivityStatus, to id: Worktree.ID, _ state: inout RepositoriesFeature.State) {
    let surface = UUID()
    state.sidebarItems[id: id]?.surfaceIDs.append(surface)
    state.sidebarItems[id: id]?.agentSnapshot.statuses.append(
      AgentStatus(agent: .claude, surfaceID: surface, state: ActivityState(status)))
  }

  @Test(.dependencies) func namesTheWorktreesWhoseAgentsStop() async {
    let store = makeStore([.working, .waiting, .finished])
    await store.send(.requestDeleteRepository(RepositoryID(Self.root)))
    let question = store.state.removalQuestion
    #expect(question?.title == "Remove ledger-api from Supacode?")
    #expect(question?.text.hasPrefix("All files stay on disk.") == true)
    #expect(question?.text.hasSuffix("2 agents will be stopped:") == true)
    #expect(question?.busy.map(\.subject.worktree) == ["owl", "main"])
    let actions = question?.actions(cancel: {}, send: { _ in }) ?? []
    #expect(actions.map(\.title) == ["Cancel", "Remove Repository"])
    #expect(!actions.flatMap(\.shortcuts).contains { $0.key == .return && $0.modifiers.isEmpty })
  }

  @Test(.dependencies) func asksAgainWhenAnotherAgentStarted() async {
    let store = makeStore([.working])
    let id = RepositoryID(Self.root)
    await store.send(.requestDeleteRepository(id))
    let agent = AgentStatus(agent: .codex, surfaceID: UUID(), state: ActivityState(.working))
    let fox = WorktreeID("\(Self.root)/fox")
    await store.send(
      .sidebarItems(.element(id: fox, action: .agentSnapshotChanged(.init(statuses: [agent], isWorking: true)))))
    await store.send(.removalQuestion(.presented(.remove)))
    #expect(store.state.removalQuestion?.hasChanged == true)
    #expect(store.state.removalQuestion?.text.hasSuffix("2 agents will be stopped:") == true)

    await store.send(.removalQuestion(.presented(.remove)))
    #expect(store.state.removalQuestion == nil)
    await store.receive(\.confirmDeleteRepository)
    await store.skipReceivedActions()
    #expect(store.state.repositories.isEmpty)
  }

  @Test(.dependencies) func asksAgainOnceARepositoryHasLoaded() async {
    let store = makeStore([.working])
    await store.send(.requestRemoveFailedRepository(RepositoryID(Self.root)))
    #expect(store.state.removalQuestion?.busy.isEmpty == true)
    await store.send(.removalQuestion(.presented(.remove)))
    #expect(store.state.removalQuestion?.hasChanged == true)
    #expect(store.state.removalQuestion?.text.hasSuffix("1 agent will be stopped:") == true)
    #expect(store.state.repositories.count == 1)
  }

  @Test(.dependencies) func saysThatARemoteOneEndsThereUnlessItsHostIsGone() async {
    let host = RemoteHost(alias: "gpu-lab")
    let main = RepositoriesFeature.remoteMainWorktree(host: host, remotePath: "/srv/tiles")
    let repository = Repository(
      location: .remote(host, path: "/srv/tiles"), kind: .git, name: "tiles", worktrees: [main])
    var state = makeState(repositories: [repository])
    state.removalQuestion = RemoveRepositoryQuestion(.repository(repository.id), in: state)
    #expect(state.removalQuestion?.text.contains("What runs in its terminals on gpu-lab will be stopped.") == true)

    state.loadFailuresByID = [repository.id: "Can’t reach gpu-lab"]
    let store = TestStore(initialState: state) { RepositoriesFeature() }
    store.exhaustivity = .off
    await store.send(.removalQuestion(.presented(.remove)))
    #expect(store.state.removalQuestion?.subject == .unloaded(repository.id))
    #expect(store.state.removalQuestion?.text.hasPrefix("Something changed since you were asked.") == true)
    #expect(store.state.removalQuestion?.text.hasSuffix("programs there keep running.") == true)
  }

  @Test(.dependencies) func aFolderGoesToTheTrashOnlyByItsOwnButton() async {
    let store = makeStore([], isFolder: true)
    let row = store.state.repositories[0].worktrees[0].id
    let target = RepositoriesFeature.DeleteWorktreeTarget(worktreeID: row, repositoryID: RepositoryID(Self.root))
    await store.send(.requestDeleteSidebarItems([target]))
    var answers: [RemoveRepositoryQuestion.Answer] = []
    let actions = store.state.removalQuestion?.actions(cancel: {}, send: { answers.append($0) }) ?? []
    #expect(actions.map(\.title) == ["Move to Trash", "Cancel", "Remove from Supacode"])
    let onlyCancelHasKeys = actions.filter { $0.title != "Cancel" }.allSatisfy(\.shortcuts.isEmpty)
    #expect(onlyCancelHasKeys)
    for action in actions { action.action() }
    #expect(answers == [.trash, .remove])
    #expect(
      store.state.removalQuestion?.text
        == "“Remove from Supacode” leaves the files on disk. No agent is running in it.")
  }

  @Test(.dependencies) func aSecondQuestionWaitsForNobody() async {
    let store = makeStore([])
    await store.send(.requestCloneRepository)
    await store.send(.requestDeleteRepository(RepositoryID(Self.root)))
    #expect(store.state.removalQuestion == nil)
  }
}
