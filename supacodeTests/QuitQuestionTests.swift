import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import SwiftUI
import Testing

@testable import SupacodeSettingsFeature
@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct QuitQuestionTests: RepositoriesFeatureTestSupport {
  /// One worktree per status, named after it.
  private func makeState(
    _ statuses: [ActivityStatus], script: String? = nil, configure: (inout AppFeature.State) -> Void = { _ in }
  ) -> AppFeature.State {
    let names = statuses.indices.map { "row\($0)" }
    let worktrees = (names + ["idle"]).map { makeWorktree(id: "/tmp/quit/\($0)", name: $0, repoRoot: "/tmp/quit") }
    var repositories = makeState(repositories: [makeRepository(id: "/tmp/quit", name: "app", worktrees: worktrees)])
    repositories.reconcileSidebarForTesting()
    for (worktree, status) in zip(worktrees, statuses) {
      repositories.sidebarItems[id: worktree.id]?.agentSnapshot.statuses = [
        AgentStatus(agent: .claude, surfaceID: UUID(), state: ActivityState(status))
      ]
    }
    if let script {
      let definition = ScriptDefinition(kind: .custom, name: script, command: script)
      repositories.sidebarItems[id: "/tmp/quit/idle"]?.runningScripts = [
        .init(id: definition.id, tint: definition.resolvedTintColor, name: script)
      ]
    }
    var state = AppFeature.State(repositories: repositories, settings: SettingsFeature.State())
    configure(&state)
    return state
  }

  private func question(
    _ state: AppFeature.State, kind: QuitQuestion.Kind = .quit, hasScripts: Bool = false, hasZmx: Bool = true
  ) -> QuitQuestion {
    QuitQuestion(kind, in: state, hasScripts: hasScripts, hasZmx: hasZmx)
  }

  @Test(.dependencies) func saysWhoWorksAndThatTheyKeepRunning() {
    let quit = question(makeState([.working, .waiting, .working, .finished]))
    #expect(
      quit.text == "2 agents are working and 1 needs you. "
        + "They keep running after you quit, and are here again when you open Supacode.")
    #expect(quit.agentRows.map(\.subject.worktree) == ["row1", "row0", "row2"])
    #expect(quit.agentRows.first?.repositoryName == "app")
  }

  @Test(.dependencies) func neverPromisesWhatEnds() {
    let quit = question(makeState([.working]), hasZmx: false)
    #expect(quit.text == "1 agent is working. All terminals will be stopped.")
    #expect(quit.actions(cancel: {}, send: { _ in }).map(\.title) == ["Cancel", "Quit and Stop All"])
  }

  @Test(.dependencies) func namesTheScriptThatStops() {
    let quit = question(makeState([], script: "npm run dev"), hasScripts: true)
    #expect(
      quit.text == "The script “npm run dev” in idle will be stopped. "
        + "Agents and terminals keep running after you quit, and are here again when you open Supacode.")
    #expect(question(makeState([]), hasScripts: true).text.hasPrefix("A script is running and will be stopped."))
  }

  @Test(.dependencies) func aRunningCloneAsksAndIsNamed() {
    let state = makeState([]) {
      let folder = URL(filePath: "/tmp/tide-tables")
      let request = RepositoryClone.Request(url: "https://a.example/x.git", destination: folder)
      $0.repositories.clones = [RepositoryClone(id: UUID(), request: request)]
    }
    #expect(question(state).text.hasPrefix("“tide-tables” will be left unfinished."))
  }

  @Test(.dependencies, arguments: [false, true])
  func returnCancelsAndNeverQuits(hasZmx: Bool) {
    let state = makeState([.working])
    for kind in [QuitQuestion.Kind.quit, .stopAll] {
      let actions = question(state, kind: kind, hasZmx: hasZmx).actions(cancel: {}, send: { _ in })
      let onReturn = actions.filter { $0.shortcuts.contains { $0.key == .return && $0.modifiers.isEmpty } }
      #expect(onReturn.map(\.title) == (kind == .quit ? ["Cancel"] : []))
    }
  }

  @Test(.dependencies) func stopAllCountsTerminalsAndWorktrees() {
    let state = makeState([.working, .waiting]) {
      $0.terminals.layouts = [
        AppFeatureDeeplinkTests.splitLayout(worktreeID: "/tmp/quit/row0"),
        AppFeatureDeeplinkTests.splitLayout(worktreeID: "/tmp/quit/row1"),
      ]
    }
    let count = state.terminals.layouts.reduce(0) { $0 + $1.layout.allContentIDs.count }
    let stop = question(state, kind: .stopAll)
    #expect(stop.title == "Stop all \(count) terminals?")
    #expect(
      stop.text == "They run in 2 worktrees. 1 agent is working and 1 needs you; all of them will be stopped. "
        + "Their tabs close. Files stay as they are.")
  }

  @Test(.dependencies) func promisesNothingForScriptTabsAndOtherComputers() {
    var state = makeState([.working, .working])
    let agents = state.repositories.sidebarItems.flatMap(\.agentSnapshot.statuses)
    let content = ContentSnapshot(
      id: ContentID(rawValue: agents[0].surfaceID), state: .terminal(TerminalContentState(workingDirectory: nil)))
    let tab = TabItem(id: TabID(), title: "Fix", content: content, isLocked: true)
    let pane = Pane(id: PaneID(), tabs: [tab], selectedTabID: tab.id)
    let layout = PaneLayout(tree: SplitTree(view: pane.id), panes: [pane], focusedPaneID: pane.id)
    state.terminals.layouts = [LayoutFeature.State(id: "/tmp/quit/row0", layout: layout)]
    #expect(
      question(state).text == "2 agents are working. 1 of them runs in a script tab and will be stopped. "
        + "All other terminals keep running after you quit, and are here again when you open Supacode.")

    state.terminals.layouts.append(AppFeatureDeeplinkTests.splitLayout(worktreeID: "me@build-box/srv/app"))
    #expect(question(state).text.contains("What runs on another computer may stop."))
  }

  private func makeStore(_ state: AppFeature.State, steps: LockIsolated<[String]>) -> TestStoreOf<AppFeature> {
    let store = TestStore(initialState: state) {
      AppFeature()
    } withDependencies: {
      $0.continuousClock = TestClock()
      $0.zmxClient.executableURL = { URL(filePath: "/zmx") }
      $0.terminalClient.hasInflightBlockingScripts = { false }
      $0.terminalClient.terminateAllSessions = { steps.withValue { $0.append("sessions") } }
      $0.appLifecycleClient.terminate = { steps.withValue { $0.append("app") } }
    }
    store.exhaustivity = .off
    return store
  }

  @Test(.dependencies, arguments: [QuitQuestion.Kind.quit, .stopAll])
  func asksAgainWhenMoreWouldBeStopped(kind: QuitQuestion.Kind) async {
    let steps = LockIsolated<[String]>([])
    let now = makeState([.working, .working])
    var state = now
    state.quitQuestion = question(makeState([.working]), kind: kind)
    let store = makeStore(state, steps: steps)
    await store.send(.quitQuestion(.presented(kind == .quit ? .quitAndStopAll : .stopAll)))
    #expect(store.state.quitQuestion?.hasChanged == true)
    #expect(store.state.quitQuestion?.text.hasPrefix("Something changed since you were asked.") == true)
    #expect(store.state.quit == nil)
    #expect(steps.value == [])
  }

  @Test(.dependencies) func quitDoesWhatItsQuestionSaid() async {
    let steps = LockIsolated<[String]>([])
    var state = makeState([.working])
    state.quitQuestion = question(state)
    state.settings.terminateSessionsOnQuit = true
    let store = makeStore(state, steps: steps)
    await store.send(.quitQuestion(.presented(.quit)))
    await store.finish()
    #expect(steps.value == ["app"])
  }

  @Test(.dependencies) func asksInAnAlertBehindAnotherDialogAndQuitsOnce() async {
    let steps = LockIsolated<[String]>([])
    let (answers, continuation) = AsyncStream<QuitQuestion.Answer>.makeStream()
    let store = makeStore(makeState([.working]), steps: steps)
    store.dependencies.appLifecycleClient.hasOpenDialog = { true }
    store.dependencies.appLifecycleClient.askToQuit = { _ in
      steps.withValue { $0.append("asked") }
      for await answer in answers { return answer }
      return nil
    }
    await store.send(.requestQuit)
    #expect(store.state.quitQuestion == nil)
    #expect(store.state.quitAlert != nil)
    await store.send(.requestQuit)
    continuation.yield(.quit)
    await store.receive(\.quitAlertAnswered)
    await store.finish()
    #expect(steps.value == ["asked", "app"])

    // Decided, and still ending its terminals.
    var state = makeState([.working])
    state.quit = AppFeature.Quit(stopsTerminals: true, isWaiting: false)
    let quitting = makeStore(state, steps: steps)
    await quitting.send(.requestQuit)
    await quitting.finish()
    #expect(quitting.state.quitQuestion == nil)
    #expect(steps.value == ["asked", "app"])
  }

  @Test(.dependencies, arguments: [false, true])
  func quittingWaitsForAClone(ends: Bool) async {
    let steps = LockIsolated<[String]>([])
    let clock = TestClock()
    var state = makeState([])
    let request = RepositoryClone.Request(url: "https://a.example/x.git", destination: URL(filePath: "/tmp/tides"))
    let clone = RepositoryClone(id: UUID(), request: request)
    state.repositories.clones = [clone]
    state.quitQuestion = question(state)
    let store = makeStore(state, steps: steps)
    store.dependencies.continuousClock = clock
    await store.send(.quitQuestion(.presented(.quit)))
    await store.receive(\.repositories.clone)
    #expect(store.state.repositories.clones[0].isCancelling)
    #expect(steps.value == [])
    if ends {
      await store.send(.repositories(.clone(clone.id, .cancelled)))
    } else {
      await clock.advance(by: .seconds(3))
    }
    await store.receive(\.quitNow)
    await store.receive(\.quitDidNotHappen)
    #expect(steps.value == ["app"])
    await clock.advance(by: .seconds(3))
    await store.finish()
    #expect(steps.value == ["app"])
  }
}
