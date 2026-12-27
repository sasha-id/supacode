import Clocks
import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import OrderedCollections
import Sharing
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct ArchiveQuestionTests: RepositoriesFeatureTestSupport {
  private static let root = "/tmp/archive-question"
  private static let script = ScriptDefinition(kind: .custom, name: "npm run dev", command: "npm run dev")

  private func worktree(_ name: String) -> Worktree {
    makeWorktree(id: "\(Self.root)/\(name)", name: name, repoRoot: Self.root)
  }

  private func target(_ name: String) -> RepositoriesFeature.ArchiveWorktreeTarget {
    .init(worktreeID: worktree(name).id, repositoryID: RepositoryID(Self.root))
  }

  /// `names` in this order in the list, after the main worktree.
  private func makeStore(
    _ names: [String], pinned: [String] = [], configure: (inout RepositoriesFeature.State) -> Void = { _ in }
  ) -> TestStoreOf<RepositoriesFeature> {
    let main = makeWorktree(id: Self.root, name: "main", repoRoot: Self.root)
    let repository = makeRepository(id: Self.root, worktrees: [main] + names.map(worktree))
    var state = makeState(repositories: [repository])
    state.$sidebar.withLock { sidebar in
      for name in names {
        let bucket: SidebarState.BucketID = pinned.contains(name) ? .pinned : .unpinned
        sidebar.insert(worktree: worktree(name).id, in: repository.id, bucket: bucket, item: .init())
      }
    }
    state.reconcileSidebarForTesting()
    configure(&state)
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.date = .constant(Date(timeIntervalSince1970: 1_000_000))
      $0.continuousClock = TestClock()
    }
    store.exhaustivity = .off
    return store
  }

  private func work(
    _ status: ActivityStatus, in name: String, agent: SkillAgent = .claude, _ state: inout RepositoriesFeature.State
  ) {
    let surface = UUID()
    state.sidebarItems[id: worktree(name).id]?.surfaceIDs.append(surface)
    state.sidebarItems[id: worktree(name).id]?.agentSnapshot.statuses.append(
      AgentStatus(agent: agent, surfaceID: surface, state: ActivityState(status)))
  }

  private func order(_ store: TestStoreOf<RepositoriesFeature>, _ bucket: SidebarState.BucketID) -> [String] {
    let items = store.state.sidebar.sections[RepositoryID(Self.root)]?.buckets[bucket]?.items
    let paths = (items?.keys.elements ?? []).map(\.rawValue).filter { $0 != Self.root }
    return paths.map { URL(fileURLWithPath: $0).lastPathComponent }
  }

  @Test(.dependencies) func archivesAtOnceAndUndoPutsItBack() async {
    let store = makeStore(["owl", "fox", "elk"], pinned: ["owl", "fox"])
    await store.send(.requestArchiveWorktree(worktree("fox").id, RepositoryID(Self.root)))
    #expect(store.state.archiveQuestion == nil)
    await store.receive(\.showMessage)
    let message = store.state.messages[id: SidebarMessage.archiveID]
    #expect(message?.title == "Archived")
    #expect(message?.detail == "fox")
    #expect(order(store, .pinned) == ["owl"])

    await store.send(.messageActionTapped(SidebarMessage.archiveID))
    await store.receive(\.unarchiveWorktrees)
    await store.receive(\.showMessage)
    #expect(store.state.messages.last?.title == "fox is back")
    #expect(store.state.messages.last?.detail == nil)
    #expect(store.state.messages.last?.action == nil)
    #expect(order(store, .pinned) == ["owl", "fox"])
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func severalAreToldOnceAndComeBackInTheirOrder() async {
    let names = ["bugfix/owl", "fox", "elk", "hen"]
    let store = makeStore(names)
    await store.send(.requestArchiveWorktrees(["elk", "bugfix/owl"].map(target)))
    await store.receive(\.showMessage)
    await store.receive(\.showMessage)
    #expect(store.state.messages.count == 1)
    let message = store.state.messages[id: SidebarMessage.archiveID]
    #expect(message?.title == "Archived 2 worktrees")
    #expect(message?.detail?.split(separator: ", ").sorted() == ["elk", "owl"])

    await store.send(.messageActionTapped(SidebarMessage.archiveID))
    await store.receive(\.unarchiveWorktrees)
    #expect(order(store, .unpinned) == ["owl", "fox", "elk", "hen"])
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies, arguments: [ActivityStatus.working, .waiting])
  func asksWhenAnAgentWouldBeStoppedAlsoAfterAMerge(status: ActivityStatus) async {
    let store = makeStore(["owl"]) { state in
      state.setWorktreeInfoForTesting(id: worktree("owl").id, pullRequest: makePullRequest(state: .merged))
      work(status, in: "owl", &state)
    }
    await store.send(.requestArchiveWorktree(worktree("owl").id, RepositoryID(Self.root)))
    let question = store.state.archiveQuestion
    let says = status == .working ? "Claude Code is working in it" : "Claude Code needs you"
    #expect(question?.title == "Archive owl?")
    #expect(
      question?.text == "\(says) and will be stopped. All its terminals close. Files and the branch stay.")
    #expect(!store.state.isWorktreeArchived(worktree("owl").id))
  }

  @Test(.dependencies) func anAgentMarkedAsReadStillWaits() async {
    let surface = UUID()
    let key = AgentPresenceFeature.PresenceKey(agent: .claude, surfaceID: surface)
    var record = AgentPresenceFeature.PresenceRecord(activity: .awaitingInput, pids: [42])
    _ = record.markRead([.waiting])
    var presence = AgentPresenceFeature.State()
    presence.bySurface[surface] = [.claude]
    presence.records[key] = record
    let store = makeStore(["owl"]) { state in
      state.sidebarItems[id: worktree("owl").id]?.surfaceIDs = [surface]
      state.sidebarItems[id: worktree("owl").id]?.agentSnapshot = presence.rowSnapshot(across: [surface])
    }
    #expect(store.state.sidebarItems[id: worktree("owl").id]?.activity.status == .idle)
    await store.send(.requestArchiveWorktree(worktree("owl").id, RepositoryID(Self.root)))
    #expect(store.state.archiveQuestion?.text.hasPrefix("Claude Code needs you and will be stopped.") == true)
    let target = RepositoriesFeature.DeleteWorktreeTarget(
      worktreeID: worktree("owl").id, repositoryID: RepositoryID(Self.root), worktree: worktree("owl"))
    let deletion = DeletionQuestionFeature.State(targets: [target], in: store.state)
    #expect(deletion.items.first?.agents.map(\.state.status) == [.waiting])
  }

  @Test(.dependencies) func archiveInsteadAsksWhereAnAgentWorks() async {
    let store = makeStore(["owl"]) { state in
      work(.working, in: "owl", &state)
      state.deletionQuestion = DeletionQuestionFeature.State()
    }
    await store.send(.deletionQuestion(.presented(.delegate(.archive([target("owl")])))))
    #expect(store.state.deletionQuestion == nil)
    #expect(store.state.archiveQuestion?.title == "Archive owl?")
    #expect(!store.state.isWorktreeArchived(worktree("owl").id))
  }

  @Test(.dependencies) func aFinishedAgentIsNotStopped() async {
    let store = makeStore(["owl"]) { work(.finished, in: "owl", &$0) }
    await store.send(.requestArchiveWorktree(worktree("owl").id, RepositoryID(Self.root)))
    #expect(store.state.archiveQuestion == nil)
    await store.receive(\.archiveWorktreeApplied)
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func namesTheScriptsItEndsAndStarts() async {
    @Shared(.repositorySettings(URL(fileURLWithPath: Self.root))) var settings
    $settings.withLock {
      // Renamed since it was started.
      $0.scripts = [ScriptDefinition(id: Self.script.id, kind: .custom, name: "dev", command: "npm run dev")]
      $0.archiveScript = "make clean"
    }
    let store = makeStore(["owl"]) { state in
      state.sidebarItems[id: worktree("owl").id]?.runningScripts = [
        .init(id: Self.script.id, tint: .blue, name: "npm run dev")
      ]
    }
    await store.send(.requestArchiveWorktree(worktree("owl").id, RepositoryID(Self.root)))
    let question = store.state.archiveQuestion
    #expect(
      question?.text == "The script “npm run dev” is running in it and will be stopped. Files and the branch stay. "
        + "But first this archive script runs:")
    #expect(question?.items.first?.question?.command == "make clean")

    // Another script than the one he read does not run.
    $settings.withLock { $0.archiveScript = "make distclean" }
    await store.send(.archiveQuestion(.presented(.archiveTapped(idleOnly: false))))
    await store.receive(\.archiveQuestion.delegate.archive)
    #expect(store.state.archiveQuestion?.hasChanged == true)
    #expect(store.state.archiveQuestion?.items.first?.question?.command == "make distclean")
  }

  @Test(.dependencies) func asksAgainWhenAnotherBranchWasCheckedOut() async {
    let store = makeStore(["owl"]) { state in
      state.githubIntegrationAvailability = .disabled
      work(.working, in: "owl", &state)
    }
    await store.send(.requestArchiveWorktree(worktree("owl").id, RepositoryID(Self.root)))
    await store.send(.worktreeBranchNameLoaded(worktreeID: worktree("owl").id, name: "fox"))
    await store.send(.archiveQuestion(.presented(.archiveTapped(idleOnly: false))))
    await store.receive(\.archiveQuestion.delegate.archive)
    #expect(store.state.archiveQuestion?.hasChanged == true)
    #expect(store.state.archiveQuestion?.title == "Archive fox?")
    await store.finish()
    await store.skipReceivedActions(strict: false)
    #expect(!store.state.isWorktreeArchived(worktree("owl").id))
  }

  @Test(.dependencies) func archivesTheIdleOnes() async {
    let store = makeStore(["owl", "fox", "elk"]) { state in
      work(.waiting, in: "owl", &state)
      work(.working, in: "fox", agent: .codex, &state)
    }
    await store.send(.requestArchiveWorktrees(["owl", "fox", "elk"].map(target)))
    guard let question = store.state.archiveQuestion else {
      Issue.record("No question")
      return
    }
    #expect(question.title == "Archive 3 worktrees?")
    #expect(question.text == "Two agents would be stopped. Files and the branch stay.")
    #expect(question.busy.map(\.summary) == ["Claude Code needs you", "Codex is working"])
    let actions = ArchiveQuestionView.actions(question) { _ in }
    #expect(actions.map(\.title) == ["Stop and Archive All", "Cancel", "Archive the 1 Idle"])

    await store.send(.archiveQuestion(.presented(.archiveTapped(idleOnly: true))))
    await store.receive(\.archiveWorktreeApplied)
    #expect(store.state.archiveQuestion == nil)
    #expect(store.state.archivedWorktreeIDs == [worktree("elk").id])
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func asksAgainWhenAnIdleOneStartedToWork() async {
    let store = makeStore(["owl", "elk"]) { work(.working, in: "owl", &$0) }
    let targets = ["owl", "elk"].map(target)
    await store.send(.requestArchiveWorktrees(targets))
    var later = store.state
    work(.working, in: "elk", &later)
    guard let shown = store.state.archiveQuestion else {
      Issue.record("No question")
      return
    }
    let now = ArchiveQuestionFeature.State(targets: targets, in: later)
    #expect(now.goesBeyond(shown, for: [worktree("elk").id]))
    #expect(!now.goesBeyond(shown, for: [worktree("owl").id]))
  }

  @Test(.dependencies) func asksWhenATerminalShowsProgress() async {
    let store = makeStore(["owl"]) { state in
      state.sidebarItems[id: worktree("owl").id]?.surfaceIDs = [UUID()]
      state.sidebarItems[id: worktree("owl").id]?.isProgressBusy = true
    }
    await store.send(.requestArchiveWorktree(worktree("owl").id, RepositoryID(Self.root)))
    #expect(
      store.state.archiveQuestion?.text
        == "A program that shows its progress is running in it and will be stopped. All its terminals close. "
        + "Files and the branch stay.")
    #expect(store.state.archiveQuestion?.items.first?.question?.button == "Stop and Archive")
    #expect(!store.state.isWorktreeArchived(worktree("owl").id))
  }

  @Test(.dependencies) func theProgressOfAnAgentOrAScriptIsNotAnotherProgram() async {
    let store = makeStore(["owl", "elk"]) { state in
      work(.working, in: "owl", &state)
      state.sidebarItems[id: worktree("elk").id]?.runningScripts = [
        .init(id: Self.script.id, tint: .blue, name: "npm run dev")
      ]
      for name in ["owl", "elk"] { state.sidebarItems[id: worktree(name).id]?.isProgressBusy = true }
    }
    await store.send(.requestArchiveWorktrees(["owl", "elk"].map(target)))
    let question = store.state.archiveQuestion
    #expect(question?.busy.map(\.summary) == ["Claude Code is working", "“npm run dev” is running"])
    #expect(question?.text == "One agent and one script would be stopped. Files and the branch stay.")
  }

  @Test(.dependencies) func aWorktreeThatShowsProgressIsNotIdle() async {
    let store = makeStore(["owl", "fox", "elk"]) { state in
      work(.waiting, in: "owl", &state)
      state.sidebarItems[id: worktree("fox").id]?.isProgressBusy = true
    }
    await store.send(.requestArchiveWorktrees(["owl", "fox", "elk"].map(target)))
    let question = store.state.archiveQuestion
    #expect(question?.text == "One agent and running programs would be stopped. Files and the branch stay.")
    #expect(question?.busy.map(\.summary) == ["Claude Code needs you", "A program is running"])
    #expect(question?.idle.map(\.id) == [worktree("elk").id])

    // A build starts under the open question.
    let projection = WorktreeRowProjection(
      surfaceIDs: [], isProgressBusy: true, hasUnseenNotifications: false, notifications: [])
    await store.send(.sidebarItems(.element(id: worktree("elk").id, action: .terminalProjectionChanged(projection))))
    await store.send(.archiveQuestion(.presented(.archiveTapped(idleOnly: true))))
    await store.receive(\.archiveQuestion.delegate.archive)
    #expect(store.state.archiveQuestion?.hasChanged == true)
    #expect(store.state.archiveQuestion?.idle.isEmpty == true)
    #expect(store.state.archivedWorktreeIDs.isEmpty)
  }

  @Test(.dependencies) func aFailedArchiveScriptIsNotCalledArchived() async {
    let store = makeStore(["owl"]) { state in
      state.sidebarItems[id: worktree("owl").id]?.lifecycle = .archiving
      state.archivesToAnnounce = [worktree("owl").id]
    }
    await store.send(.archiveScriptCompleted(worktreeID: worktree("owl").id, exitCode: 1, tabId: nil))
    let failure = store.state.messages
    #expect(failure.map(\.kind) == [.failure])

    // Nor is a later one from outside. That takes the failure away.
    await store.receive(\.sidebarItems)
    await store.send(.archiveWorktreeConfirmed(worktree("owl").id, RepositoryID(Self.root)))
    await store.receive(\.archiveWorktreeApplied)
    #expect(store.state.messages.isEmpty)
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func archivingFromOutsideShowsNoMessage() async {
    let store = makeStore(["owl"])
    await store.send(.archiveWorktreeConfirmed(worktree("owl").id, RepositoryID(Self.root)))
    await store.receive(\.archiveWorktreeApplied)
    #expect(store.state.messages.isEmpty)
    await store.skipInFlightEffects(strict: false)
  }
}
