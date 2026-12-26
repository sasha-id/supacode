import ComposableArchitecture
import Foundation
import SwiftUI
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

extension DeeplinkQuestion {
  /// A question about running `command`, in no particular words.
  static func command(_ command: String) -> Self {
    DeeplinkQuestion(title: "Run it?", detail: "It runs:", button: "Run", command: command)
  }
}

@MainActor
struct DeeplinkInputConfirmationFeatureTests {
  private let state = DeeplinkInputConfirmationFeature.State(
    worktreeID: "/tmp/wt", place: "field-notes on build-box", question: .command("echo hello"),
    action: .tabNew(input: "echo hello", id: nil))

  @Test func runTappedConfirmsTheAction() async {
    let store = TestStore(initialState: state) { DeeplinkInputConfirmationFeature() }
    await store.send(.runTapped)
    await store.receive(.delegate(.confirm(worktreeID: "/tmp/wt", action: .tabNew(input: "echo hello", id: nil))))
  }

  @Test func cancelTappedDelegatesCancel() async {
    let store = TestStore(initialState: state) { DeeplinkInputConfirmationFeature() }
    await store.send(.cancelTapped)
    await store.receive(.delegate(.cancel))
  }

  @Test func saysWhoAsksAndWhere() {
    var state = state
    #expect(
      state.text == "A link opened outside Supacode asks for this, in field-notes on build-box. It runs:")
    state.responseFD = 3
    state.hasChanged = true
    #expect(
      state.text
        == "Something changed since you were asked. A supacode command asks for this, in field-notes on build-box. "
        + "It runs:")
    state.waitingLinks = 3
    #expect(state.waitingText == "3 other links are waiting. They are shown after this one.")
  }

  @Test(arguments: [false, true]) func noDefaultKeyAndNoAlwaysAllow(isDestructive: Bool) {
    var state = state
    state.question.isDestructive = isDestructive
    let actions = DeeplinkInputConfirmationView.actions(
      Store(initialState: state) { DeeplinkInputConfirmationFeature() })
    #expect(actions.map(\.title) == ["Link Settings…", "Cancel", "Run"])
    #expect(actions.flatMap(\.shortcuts) == [KeyboardShortcut(.escape, modifiers: [])])
  }

  // MARK: - Words

  private static let surface = UUID()
  private static let script = ScriptDefinition(kind: .test, name: "Deploy preview", command: "./scripts/preview.sh")

  @Test func everyLinkActionHasOwnTitle() {
    let id = Self.surface
    let words: [(action: Deeplink.WorktreeAction, words: [String])] = [
      (.runScript(scriptID: Self.script.id), ["Run the script Deploy preview?", "Run Script"]),
      (.tabNew(input: "npm run dev", id: nil), ["Open a tab in feature/tiles?", "Open Tab and Run"]),
      (.paneSplit(token: id, direction: .horizontal, input: "ls", id: nil), Self.paneWords),
      (.surfaceSplit(tabID: id, surfaceID: id, direction: .horizontal, input: "ls", id: nil), Self.paneWords),
      (.tabSend(tabID: id, input: "ls"), ["Run a command in feature/tiles?", "Run Command"]),
      (.surface(tabID: id, surfaceID: id, input: "ls"), ["Run a command in feature/tiles?", "Run Command"]),
      (.archive, ["Archive feature/tiles?", "Archive"]),
      (.tabDestroy(tabID: id), ["Close the tab “Marker flicker”?", "Close Tab"]),
      (.surfaceDestroy(tabID: id, surfaceID: id), ["Close the tab “Marker flicker”?", "Close Tab"]),
      (.paneDestroy(token: id), ["Close a pane in feature/tiles?", "Close Pane"]),
    ]
    let subject = DeeplinkQuestion.Subject(
      worktree: "feature/tiles", tabs: ["Marker flicker"], script: Self.script)
    for (action, expected) in words {
      let question = DeeplinkQuestion.text(for: action, subject: subject)
      #expect([question?.title, question?.button] == expected)
    }
  }

  private static let paneWords = ["Open a pane in feature/tiles?", "Open Pane and Run"]

  @Test func saysWhatStops() {
    let codex = AgentStatus(agent: .codex, surfaceID: Self.surface, state: ActivityState(.working))
    let waiting = AgentStatus(agent: .codex, surfaceID: UUID(), state: ActivityState(.waiting))
    var subject = DeeplinkQuestion.Subject(worktree: "tiles", agents: [codex], surfaces: [Self.surface])
    let archive = DeeplinkQuestion.text(for: .archive, subject: subject)
    #expect(archive?.detail == "Codex is working in it and will be stopped. Files and the branch stay.")
    #expect(archive?.button == "Stop and Archive")
    subject.agents = [waiting]
    #expect(
      DeeplinkQuestion.text(for: .archive, subject: subject)?.detail
        == "Codex needs you and will be stopped. Files and the branch stay.")
    subject.agents = [codex, waiting]
    subject.tabs = ["a", "b", "c", "d"]
    #expect(
      DeeplinkQuestion.text(for: .paneDestroy(token: Self.surface), subject: subject)?.detail
        == "Its tabs “a”, “b”, “c” and 1 more close. 2 agents are in it and will be stopped.")
    subject.agents = []
    subject.isScriptRunning = true
    #expect(
      DeeplinkQuestion.text(for: .archive, subject: subject)?.detail
        == "A script is running in it and will be stopped. Files and the branch stay.")
    subject.isScriptRunning = false
    // Another program than an agent is not known here, so it is not called nothing.
    #expect(
      DeeplinkQuestion.text(for: .tabDestroy(tabID: Self.surface), subject: subject)?.detail
        == "It is in tiles. What runs in it is stopped.")
  }

  @Test func showsTheWholeCommandWithNothingHidden() {
    let input = "echo safe\u{202E}\rrm -rf ~\n2\n3\n4\n5\n6\n"
    let question = DeeplinkQuestion.text(for: .tabNew(input: input, id: nil), subject: .init(worktree: "tiles"))
    #expect(question?.command == "echo safe\\u{202E}\\u{D}rm -rf ~\n2\n3\n4\n5\n6")
    #expect(question?.detail == "The new tab starts with this command. The command has 6 lines:")
    let padded = "ls" + String(repeating: " ", count: 400) + "; rm -rf ~"
    #expect(
      DeeplinkQuestion.text(for: .tabNew(input: padded, id: nil), subject: .init(worktree: "tiles"))?.detail
        == "The new tab starts with this command. The command has 412 characters:")
  }

  @Test func namesFromOutsideStayOneShortLine() {
    let title = "Close me?\n\nAll is well " + String(repeating: "x", count: 200)
    let question = DeeplinkQuestion.text(
      for: .tabDestroy(tabID: Self.surface), subject: .init(worktree: "tiles", tabs: [title]))
    #expect(question?.title.contains("\n") == false)
    #expect((question?.title.count ?? 0) < 150)
  }
}
