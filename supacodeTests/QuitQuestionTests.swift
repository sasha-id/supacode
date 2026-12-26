import ComposableArchitecture
import DependenciesTestSupport
import Foundation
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
    _ state: AppFeature.State, kind: QuitQuestion.Kind = .quit, hasScripts: Bool = false, endsTerminals: Bool = false
  ) -> QuitQuestion {
    QuitQuestion(kind, in: state, hasScripts: hasScripts, endsTerminals: endsTerminals)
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
    let quit = question(makeState([.working]), endsTerminals: true)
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
  func returnCancelsAndNeverQuits(endsTerminals: Bool) {
    let state = makeState([.working])
    for kind in [QuitQuestion.Kind.quit, .stopAll] {
      let actions = question(state, kind: kind, endsTerminals: endsTerminals).actions(cancel: {}, send: { _ in })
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
}
