import Foundation
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct ToolbarScriptsTests {
  private let run = ScriptDefinition(kind: .run, command: "npm run dev")
  private let types = ScriptDefinition(kind: .custom, name: "Check types", command: "tsc")
  private let deploy = ScriptDefinition(kind: .custom, name: "Deploy preview", command: "deploy")
  private let blank = ScriptDefinition(kind: .custom, name: "Clean up", command: "  ")

  private func running(_ name: String?, id: UUID = UUID(), at seconds: TimeInterval) -> ToolbarScripts.Running {
    .init(id: id, tint: .green, name: name, startedAt: Date(timeIntervalSince1970: seconds))
  }

  @Test func runButtonStates() {
    let server = running("Dev server", at: 1)
    let tests = running("Test", at: 2)
    func button(_ running: [ToolbarScripts.Running], _ repository: [ScriptDefinition]?) -> ToolbarScripts.Button {
      ToolbarScripts(running: running, repository: repository, global: []).button
    }
    #expect(button([], []) == .setUp)
    #expect(button([], [types, run]) == .run(run))
    // No script of kind "Run": the click must not pick one.
    #expect(button([], [types]) == .list(running: 0))
    // Not read yet is not "none".
    #expect(button([], nil) == .list(running: 0))
    #expect(button([tests], [run]) == .stop(tests))
    #expect(button([server, tests], [run]) == .list(running: 2))
    #expect(button([tests], []).title == "Stop Test")
    #expect(button([server, tests], []).title == "2 Scripts Running…")
  }

  @Test func listHasRunningThenRepositoryThenEverywhere() {
    let late = running("Check types", id: types.id, at: 20)
    // Deleted from the settings while it runs.
    let early = running(nil, at: 10)
    let scripts = ToolbarScripts(running: [late, early], repository: [run, types], global: [deploy, blank])

    #expect(scripts.running == [early, late])
    #expect(scripts.running[0].title == "Script")
    #expect(scripts.repository == [run])
    #expect(scripts.everywhere == [deploy, blank])
    #expect(scripts.entries == [.stop(early.id), .stop(late.id), .stopAll, .run(run.id), .run(deploy.id), .edit])
  }

  @Test func scriptsWaitForTheRepositorysSettings() {
    let scripts = ToolbarScripts(running: [], repository: nil, global: [deploy])
    #expect(scripts.everywhere.isEmpty)
    #expect(scripts.entries == [.edit])
  }

  @Test func arrowKeysStayInTheList() {
    let scripts = ToolbarScripts(running: [], repository: [run, blank, types], global: [])
    #expect(scripts.entry(after: nil, by: 1) == .run(run.id))
    #expect(scripts.entry(after: nil, by: -1) == .edit)
    #expect(scripts.entry(after: .run(run.id), by: 1) == .run(types.id))
    #expect(scripts.entry(after: .run(run.id), by: -1) == .run(run.id))
    #expect(scripts.entry(after: .edit, by: 1) == .edit)
    // Gone meanwhile.
    #expect(scripts.entry(after: .stopAll, by: 1) == .run(run.id))
  }

  @Test func namesAreShortAndOneLine() {
    #expect(ToolbarScripts.short("Dev server") == "Dev server")
    #expect(ToolbarScripts.short("Deploy preview to staging") == "Deploy preview to…")
    #expect(ToolbarScripts.short("One\nTwo") == "One")
  }

  @Test(arguments: [(-3.0, "0s"), (40, "40s"), (60, "1m"), (720, "12m")])
  func age(seconds: TimeInterval, expected: String) {
    let start = Date(timeIntervalSince1970: 1_000)
    #expect(ToolbarScripts.age(since: start, now: start.addingTimeInterval(seconds)) == expected)
  }
}
