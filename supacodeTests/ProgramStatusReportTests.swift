import Foundation
import GhosttyKit
import SupacodeSettingsShared
import Testing

@testable import supacode

struct ProgramStatusReportTests {
  private func base64(_ text: String) -> String { Data(text.utf8).base64EncodedString() }

  // MARK: - What the installed agents send.

  @Test func claudeSaysWhatItNeeds() {
    let message = "approve Bash: touch a (A · B)"
    #expect(
      ProgramStatusReport.parse("state=blocked:app=claude-code:kind=permission:msg=\(base64(message))")
        == ProgramStatusReport(state: .blocked, agent: .claude, kind: .permission, message: message))
  }

  @Test func codexSendsNoText() {
    #expect(
      ProgramStatusReport.parse("state=blocked:app=codex:kind=permission")
        == ProgramStatusReport(state: .blocked, agent: .codex, kind: .permission))
  }

  @Test func clearNamesNoProgram() {
    #expect(ProgramStatusReport.parse("state=clear") == .clear)
  }

  @Test(arguments: ProgramStatusReport.State.allCases)
  func everyStateIsRead(_ state: ProgramStatusReport.State) {
    #expect(ProgramStatusReport.parse("state=\(state.rawValue):app=codex")?.state == state)
  }

  // MARK: - What is dropped.

  @Test(arguments: [
    "", "?", "app=codex", "state=paused:app=codex",
    // A part of an agent's work, and programs that are no known agent.
    "state=done:app=codex:id=review", "state=clear:id=a@b", "state=clear:id=", "state=working:app=cargo",
    "state=working", "state=clear:app=cargo",
    // Text that is not base64.
    "state=done:app=codex:msg=Y", "state=done:app=codex:msg=!!!!",
  ])
  func otherReportsAreDropped(_ payload: String) {
    #expect(ProgramStatusReport.parse(payload) == nil)
  }

  @Test(arguments: ["line\nbreak", "\u{1B}]9;x\u{07}", "del\u{7F}", "c1\u{9B}"])
  func textWithAControlCharacterIsDropped(_ text: String) {
    #expect(ProgramStatusReport.parse("state=blocked:app=codex:msg=\(base64(text))") == nil)
  }

  @Test func textIsBounded() {
    let longest = String(repeating: "m", count: 2048)
    #expect(ProgramStatusReport.parse("state=error:app=codex:msg=\(base64(longest))")?.message == longest)
    #expect(ProgramStatusReport.parse("state=error:app=codex:msg=\(base64(longest + "m"))") == nil)
    #expect(ProgramStatusReport.parse("state=idle:app=codex:x=" + String(repeating: "x", count: 4096)) == nil)
  }

  // MARK: - What is forgiven.

  @Test func unknownPairsSpacesAndMissingPaddingAreFine() {
    #expect(
      ProgramStatusReport.parse(" state = done : app = pi :oops:future=yes:kind=permission:msg=YWI")
        == ProgramStatusReport(state: .done, agent: .pi, message: "ab"))
    #expect(ProgramStatusReport.parse("state=idle:app=omp:state=working")?.state == .working)
  }

  // MARK: - The same rules for a live terminal.

  @MainActor private func deliver(
    state: ghostty_action_program_status_state_e, id: String = "", app: String = "codex", msg: String = ""
  ) -> [ProgramStatusReport] {
    let bridge = GhosttySurfaceBridge()
    var received: [ProgramStatusReport] = []
    bridge.onProgramStatus = { received.append($0) }
    id.withCString { id in
      app.withCString { app in
        msg.withCString { msg in
          var action = ghostty_action_s()
          action.tag = GHOSTTY_ACTION_PROGRAM_STATUS
          action.action.program_status = ghostty_action_program_status_s(
            state: state, kind: GHOSTTY_ACTION_PROGRAM_STATUS_KIND_QUESTION, progress: -1, id: id, app: app,
            title: id, msg: msg)
          _ = bridge.handleAction(target: ghostty_target_s(), action: action)
        }
      }
    }
    return received
  }

  @MainActor @Test func aLiveReportIsReadTheSameWay() {
    let blocked = GHOSTTY_ACTION_PROGRAM_STATUS_STATE_BLOCKED
    #expect(
      deliver(state: blocked, msg: "Which one?") == [
        ProgramStatusReport(state: .blocked, agent: .codex, kind: .question, message: "Which one?")
      ])
    #expect(deliver(state: GHOSTTY_ACTION_PROGRAM_STATUS_STATE_CLEAR, app: "") == [.clear])
    #expect(deliver(state: blocked, id: "review").isEmpty)
    #expect(deliver(state: blocked, app: "cargo").isEmpty)
    #expect(deliver(state: ghostty_action_program_status_state_e(rawValue: 99)).isEmpty)
  }

  /// A command that began before the terminal hibernated ends in one that never saw it start.
  @MainActor @Test func aCommandEndClearsTheReportWithoutItsStart() async {
    let view = GhosttySurfaceView(
      id: UUID(),
      runtime: GhosttyRuntime(
        configResolutionPlan: .init(loadUserDefaultFiles: false, loadSupacodeUserConfig: false)),
      workingDirectory: nil,
      command: #"printf '\033]7501;state=blocked:app=codex\007\033]133;D;1\007\033]2;end\007'; read -r _"#,
      disableShellIntegration: true, initialGeometry: .fallback, context: GHOSTTY_SURFACE_CONTEXT_WINDOW)
    defer { view.closeSurface() }
    let (reports, continuation) = AsyncStream<ProgramStatusReport>.makeStream()
    view.bridge.onProgramStatus = { continuation.yield($0) }
    view.bridge.onTitleChange = { if $0 == "end" { continuation.finish() } }
    var received: [ProgramStatusReport] = []
    for await report in reports { received.append(report) }
    #expect(received == [ProgramStatusReport(state: .blocked, agent: .codex), .clear])
  }

  @Test func everyLiveStateAndKindHasItsOwn() {
    let states = [
      GHOSTTY_ACTION_PROGRAM_STATUS_STATE_IDLE, GHOSTTY_ACTION_PROGRAM_STATUS_STATE_WORKING,
      GHOSTTY_ACTION_PROGRAM_STATUS_STATE_DONE, GHOSTTY_ACTION_PROGRAM_STATUS_STATE_BLOCKED,
      GHOSTTY_ACTION_PROGRAM_STATUS_STATE_ERROR, GHOSTTY_ACTION_PROGRAM_STATUS_STATE_CLEAR,
    ]
    #expect(states.map { ProgramStatusReport.State($0) } == ProgramStatusReport.State.allCases)
    let kinds = [
      GHOSTTY_ACTION_PROGRAM_STATUS_KIND_PERMISSION, GHOSTTY_ACTION_PROGRAM_STATUS_KIND_QUESTION,
      GHOSTTY_ACTION_PROGRAM_STATUS_KIND_AUTH,
    ]
    #expect(kinds.map { ProgramStatusReport.Kind($0) } == ProgramStatusReport.Kind.allCases)
    #expect(ProgramStatusReport.Kind(GHOSTTY_ACTION_PROGRAM_STATUS_KIND_NONE) == nil)
  }
}
