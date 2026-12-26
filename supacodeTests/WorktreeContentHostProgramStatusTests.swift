import Clocks
import ConcurrencyExtras
import Dependencies
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import Sharing
import SupacodeSettingsShared
import Testing

@testable import supacode

/// OSC 7501 reports on their way through a worktree's terminals, live or hibernated.
@Suite(.dependency(\.date, .constant(Date(timeIntervalSince1970: 0))))
@MainActor
struct WorktreeContentHostProgramStatusTests {
  private let surfaceID = UUID()
  private let clock = TestClock()

  /// The tab has no live surface, so the terminal is a hibernated one.
  private func makeHost() -> WorktreeContentHost {
    let paneID = PaneID()
    let tab = TabItem(
      id: TabID(rawValue: surfaceID), title: "Tab",
      content: ContentSnapshot(
        id: ContentID(rawValue: surfaceID), state: .terminal(TerminalContentState(workingDirectory: nil))))
    let layout = PaneLayout(
      tree: SplitTree(view: paneID),
      panes: [Pane(id: paneID, tabs: [tab], selectedTabID: tab.id)],
      focusedPaneID: paneID)
    let host = WorktreeContentHost(
      worktree: Worktree(
        id: WorktreeID("/tmp/repo/wt-status"), name: "wt-status", detail: "",
        workingDirectory: URL(fileURLWithPath: "/tmp/repo/wt-status"),
        repositoryRootURL: URL(fileURLWithPath: "/tmp/repo")),
      runtime: ContentRuntime(), clock: clock, runSetupScript: false)
    host.layout = { layout }
    host.registerSurfaceState(for: surfaceID)
    return host
  }

  private func dormant(_ code: Int, _ payload: String, to host: WorktreeContentHost) {
    host.handleDormantOSCSequence(
      surfaceID: surfaceID, sequence: ZmxOSCSequence(code: code, payload: Array(payload.utf8)))
  }

  private func hookText(_ body: String, to host: WorktreeContentHost) {
    let encoded = Data(body.utf8).base64EncodedString()
    host.handleContextSignal(
      surfaceID: surfaceID, id: "claude", metadata: "kind=notify;title=;body=\(encoded)")
  }

  private func blocked(_ message: String?) -> ProgramStatusReport {
    ProgramStatusReport(state: .blocked, agent: .claude, kind: .permission, message: message)
  }

  /// Lets a held text reach its sleep, then ends the hold.
  private func passHold() async {
    await Task.megaYield()
    await clock.advance(by: .seconds(1))
    await Task.megaYield()
  }

  // MARK: - Hibernated terminals.

  @Test func aHibernatedTerminalReports() {
    let host = makeHost()
    var reports: [ProgramStatusReport] = []
    host.onProgramStatus = { reports.append($1) }

    dormant(7501, "state=working:app=codex", to: host)
    dormant(7501, "?", to: host)
    dormant(7501, "state=blocked:app=codex:kind=permission", to: host)
    #expect(
      reports == [
        ProgramStatusReport(state: .working, agent: .codex),
        ProgramStatusReport(state: .blocked, agent: .codex, kind: .permission),
      ])
  }

  @Test func aProgramThatReportedEndsAtThePrompt() {
    let host = makeHost()
    var reports: [ProgramStatusReport] = []
    host.onProgramStatus = { reports.append($1) }

    dormant(133, "D;0", to: host)
    #expect(reports.isEmpty)
    dormant(7501, "state=working:app=codex", to: host)
    dormant(133, "A", to: host)
    dormant(133, "D;130", to: host)
    dormant(133, "D;0", to: host)
    #expect(reports == [ProgramStatusReport(state: .working, agent: .codex), .clear])
  }

  @Test func aTerminalThatIsGoneIsNotReported() {
    let host = makeHost()
    host.onProgramStatus = { _, _ in Issue.record("Unknown terminal") }
    host.handleProgramStatus(surfaceID: UUID(), report: blocked("Run rm?"))
    #expect(host.notifications.isEmpty)
  }

  // MARK: - Texts.

  @Test func theQuestionIsToldOnceAndNotReplacedByAGeneralLine() async {
    let host = makeHost()
    host.handleProgramStatus(surfaceID: surfaceID, report: blocked("approve Bash: touch a"))
    host.handleProgramStatus(surfaceID: surfaceID, report: blocked("approve Bash: touch a"))
    await passHold()
    hookText("Claude needs your permission", to: host)
    host.handleAgentOSCNotification(title: "", body: "Claude needs your permission", surfaceID: surfaceID)
    await passHold()
    #expect(host.notifications.map(\.title) == ["Claude Code"])
    #expect(host.notifications.map(\.body) == ["approve Bash: touch a"])
  }

  @Test(arguments: [true, false])
  func withoutAReportedQuestionTheAgentsOwnTextIsKept(_ isTextFirst: Bool) async {
    let host = makeHost()
    let text = { host.handleAgentOSCNotification(title: "", body: "Approve touch a?", surfaceID: surfaceID) }
    if isTextFirst { text() }
    host.handleProgramStatus(surfaceID: surfaceID, report: blocked(nil))
    if !isTextFirst { text() }
    await passHold()
    #expect(host.notifications.map(\.body) == ["Approve touch a?"])
  }

  @Test func withoutAnyTextTheKindIsTold() async {
    let host = makeHost()
    host.handleProgramStatus(surfaceID: surfaceID, report: blocked(nil))
    await passHold()
    #expect(host.notifications.map(\.body) == ["Needs your permission"])
  }

  @Test func finishedNeverNotifiesButTheAgentsLastMessageStays() async {
    let host = makeHost()
    for state in [ProgramStatusReport.State.working, .done] {
      host.handleProgramStatus(surfaceID: surfaceID, report: ProgramStatusReport(state: state, agent: .claude))
    }
    await passHold()
    #expect(host.notifications.isEmpty)
    hookText("Claude is waiting for your input", to: host)
    host.handleAgentOSCNotification(title: "", body: "Claude is waiting for your input", surfaceID: surfaceID)
    await passHold()
    #expect(host.notifications.isEmpty)
    hookText("All tests pass now.", to: host)
    #expect(host.notifications.map(\.body) == ["All tests pass now."])
  }

  @Test func anErrorIsToldWithItsMessage() async {
    let host = makeHost()
    host.handleProgramStatus(
      surfaceID: surfaceID, report: ProgramStatusReport(state: .error, agent: .claude, message: "API Error: 400"))
    await passHold()
    #expect(host.notifications.map(\.body) == ["API Error: 400"])
  }

  @Test func withRichNotificationsOffOnlyTheAgentsOwnTextIsTold() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.richAgentNotificationsEnabled = false }
    let host = makeHost()
    host.handleProgramStatus(surfaceID: surfaceID, report: blocked("approve Bash: touch a"))
    host.handleAgentOSCNotification(title: "", body: "Claude needs your permission", surfaceID: surfaceID)
    await passHold()
    #expect(host.notifications.map(\.body) == ["Claude needs your permission"])
  }

  @Test func aLongTextIsCut() {
    let report = blocked(String(repeating: "x", count: 1500))
    #expect(AgentSignal.notificationBody(for: report)?.count == 1000)
  }
}
