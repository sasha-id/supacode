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

  @Test func theSameReportTwiceInARowIsPassedOnOnce() {
    let host = makeHost()
    var reports: [ProgramStatusReport] = []
    host.onProgramStatus = { reports.append($1) }

    host.handleProgramStatus(surfaceID: surfaceID, report: .clear)
    host.handleProgramStatus(surfaceID: surfaceID, report: ProgramStatusReport(state: .clear, agent: .codex))
    for report in [blocked("Run rm?"), blocked("Run rm?"), blocked("Run ls?"), .clear, .clear, blocked("Run ls?")] {
      host.handleProgramStatus(surfaceID: surfaceID, report: report)
    }
    #expect(reports == [blocked("Run rm?"), blocked("Run ls?"), .clear, blocked("Run ls?")])
  }

  // MARK: - Texts.

  @Test func theQuestionIsToldOnceAndNotReplacedByAGeneralLine() async {
    let host = makeHost()
    host.handleProgramStatus(surfaceID: surfaceID, report: blocked("approve Bash: touch a"))
    host.handleProgramStatus(surfaceID: surfaceID, report: blocked("approve Bash: touch a"))
    await passHold()
    hookText("Claude needs your permission", to: host)
    hookText("Claude Code needs your approval for the plan", to: host)
    host.handleAgentOSCNotification(title: "", body: "Claude needs your permission", surfaceID: surfaceID)
    await passHold()
    host.handleAgentOSCNotification(title: "", body: "approve Bash: touch a", surfaceID: surfaceID)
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

  @Test func anotherTextIsKeptWhileAQuestionIsShown() async {
    let host = makeHost()
    host.handleProgramStatus(surfaceID: surfaceID, report: blocked("approve Bash: touch a"))
    await passHold()
    host.handleAgentOSCNotification(title: "", body: "Build finished", surfaceID: surfaceID)
    await passHold()
    hookText("review needs your input", to: host)
    #expect(
      host.notifications.map(\.body) == ["review needs your input", "Build finished", "approve Bash: touch a"])
  }

  @Test func aHeldTextEndsWithTheStateItIsAbout() async {
    let host = makeHost()
    let codex = { ProgramStatusReport(state: $0, agent: .codex) }
    // Answered at once, with the held text from the report and from Codex itself.
    host.handleProgramStatus(surfaceID: surfaceID, report: codex(.blocked))
    host.handleProgramStatus(surfaceID: surfaceID, report: codex(.working))
    await passHold()
    host.handleProgramStatus(surfaceID: surfaceID, report: codex(.blocked))
    host.handleAgentOSCNotification(title: "", body: "Approve touch a?", surfaceID: surfaceID)
    host.handleProgramStatus(surfaceID: surfaceID, report: .clear)
    await passHold()
    #expect(host.notifications.isEmpty)

    host.handleProgramStatus(surfaceID: surfaceID, report: codex(.blocked))
    host.handleProgramStatus(surfaceID: surfaceID, report: codex(.error))
    await passHold()
    #expect(host.notifications.map(\.body) == ["Stopped with an error"])
  }

  @Test func theLastMessageOfATurnOutlivesTheReportThatItIsDone() async {
    let host = makeHost()
    host.handleProgramStatus(surfaceID: surfaceID, report: ProgramStatusReport(state: .working, agent: .codex))
    host.handleAgentOSCNotification(title: "", body: "All tests pass now.", surfaceID: surfaceID)
    host.handleProgramStatus(surfaceID: surfaceID, report: ProgramStatusReport(state: .done, agent: .codex))
    await passHold()
    #expect(host.notifications.map(\.body) == ["All tests pass now."])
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

  @Test func withoutTheLastMessageNothingAnAgentSaysIsTold() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.richAgentNotificationsEnabled = false }
    let host = makeHost()
    var received: [String] = []
    var reports = 0
    host.onNotificationReceived = { _, _, body, _ in received.append(body) }
    host.onProgramStatus = { _, _ in reports += 1 }
    hookText("Tests pass", to: host)
    host.handleProgramStatus(surfaceID: surfaceID, report: blocked("approve Bash: touch a"))
    host.handleAgentOSCNotification(title: "", body: "Approve touch a?", surfaceID: surfaceID)
    await passHold()
    #expect(reports == 1)
    #expect(host.notifications.isEmpty)
    #expect(received.isEmpty)

    // An agent that reports no state by itself is known by its integration.
    host.handleProgramStatus(surfaceID: surfaceID, report: .clear)
    let record = TerminalLayoutSnapshot.SurfaceAgentRecord(agent: "codex", pids: [], activity: "idle")
    host.hibernationAgentsBySurface = { [surfaceID] in [surfaceID: [record]] }
    host.handleAgentOSCNotification(title: "", body: "Which file?", surfaceID: surfaceID)
    await passHold()
    #expect(received.isEmpty)
  }

  @Test func withoutTheLastMessageOtherProgramsAreStillTold() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.richAgentNotificationsEnabled = false }
    let host = makeHost()
    host.handleAgentOSCNotification(title: "", body: "Build finished", surfaceID: surfaceID)
    await passHold()
    #expect(host.notifications.map(\.body) == ["Build finished"])
  }

  @Test func aLongTextIsCut() {
    let report = blocked(String(repeating: "x", count: 1500))
    #expect(AgentSignal.notificationBody(for: report)?.count == 1000)
  }
}
