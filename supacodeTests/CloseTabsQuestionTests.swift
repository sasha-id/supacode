import AppKit
import Foundation
import SwiftUI
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

/// What the question before closing tabs says and does, and where pane windows open.
@MainActor
struct CloseTabsQuestionTests {
  private final class Chrome: TabChrome {
    var agent: AgentStatus?
    var ending: TabEnding?
    let isReadOnly = false
  }

  private final class Content: TabContent {
    let id: ContentID
    let kind: ContentKind = .terminal
    let live = Chrome()
    var chrome: (any TabChrome)? { live }
    var renderer: NSView?
    var isBusy = false

    init(id: ContentID) { self.id = id }

    func startSession(at geometry: ContentGeometry) { renderer = NSView() }
    func hibernate() { renderer = nil }
    func tearDown() { renderer = nil }
    func snapshot() -> ContentSnapshot {
      ContentSnapshot(id: id, state: .terminal(TerminalContentState(workingDirectory: nil)))
    }
  }

  private static func agent(_ agent: SkillAgent, _ status: ActivityStatus) -> AgentStatus {
    AgentStatus(agent: agent, surfaceID: UUID(), state: ActivityState(status))
  }

  private static func tab(_ title: String = "Tab", _ work: ClosingTab.Work = .none) -> ClosingTab {
    ClosingTab(id: TabID(), title: title, work: work)
  }

  /// What the question reads of a tab with `content`.
  private static func work(host: RemoteHost? = nil, _ prepare: (Content) -> Void) -> ClosingTab.Work {
    let content = Content(id: ContentID())
    let runtime = ContentRuntime()
    #expect(runtime.provision(content, at: .fallback))
    prepare(content)
    return ClosingTab(
      TabItem(id: TabID(), title: "Tab", content: content.snapshot()), runtime: runtime, host: host
    ).work
  }

  @Test func closeNamesAgent() {
    let codex = Self.agent(.codex, .working)
    let question = CloseTabsQuestion(tabs: [Self.tab("Fix the login", .agent(codex))])
    #expect(question.title(name: nil) == "Close the tab “Fix the login”?")
    #expect(question.text == "Codex is working in it and will be stopped.")
    // An agent renames its tab while the question stands there.
    #expect(question.title(name: "Fix the logout") == "Close the tab “Fix the logout”?")
  }

  @Test func closeSixIdle() {
    let busy = [Self.tab("One", .agent(Self.agent(.claude, .waiting))), Self.tab("Two", .program)]
    let idle = (0..<6).map { Self.tab("Idle \($0)") }
    let question = CloseTabsQuestion(tabs: busy + idle)
    #expect(question.title(name: nil) == "Close 8 tabs?")
    #expect(question.text == "Two of them are busy and will be stopped.")
    #expect(question.affected == busy)

    var closed: [TabID] = []
    var isOnlyIdle = false
    let actions = question.actions {
      closed = $0
      isOnlyIdle = $1
    } cancel: {
    }
    #expect(actions.map(\.title) == ["Cancel", "Close All 8", "Close the 6 Idle"])
    actions[2].action()
    #expect(closed == idle.map(\.id) && isOnlyIdle)
    actions[1].action()
    #expect(closed == question.tabs.map(\.id) && !isOnlyIdle)
  }

  @Test func asleepText() {
    let asleep = Self.work { $0.hibernate() }
    #expect(asleep == .asleep)
    let one = CloseTabsQuestion(tabs: [Self.tab("One", asleep)])
    #expect(one.text == "It is asleep, so Supacode cannot tell whether something is still running in it.")
    // It does not count as idle, and an agent known to work in it is named.
    #expect(CloseTabsQuestion(tabs: [Self.tab("One", asleep), Self.tab()]).idle.count == 1)
    let codex = Self.agent(.codex, .working)
    #expect(
      Self.work {
        $0.hibernate()
        $0.live.agent = codex
      } == .agent(codex))
  }

  @Test func aLostConnectionMayStillRunOnItsHost() {
    let lost = Self.work(host: RemoteHost(alias: "devbox")) {
      $0.live.ending = .connectionLost(since: Date(timeIntervalSince1970: 0))
      $0.live.agent = Self.agent(.codex, .working)
      $0.isBusy = true
    }
    #expect(lost == .connectionLost(host: "devbox"))
    #expect(Self.tab("One", lost).summary == "May still be running on devbox")
    #expect(CloseTabsQuestion(tabs: [Self.tab("One", lost), Self.tab()]).idle.count == 1)
  }

  @Test func onlyWhatRunsCountsAsBusy() {
    #expect(Self.work { _ in } == .none)
    #expect(Self.work { $0.isBusy = true } == .program)
  }

  @Test func returnDoesNotClose() {
    let plainReturn = KeyboardShortcut(.return, modifiers: [])
    for tabs in [[Self.tab()], [Self.tab(), Self.tab("Two", .program)]] {
      let actions = CloseTabsQuestion(tabs: tabs).actions { _, _ in
      } cancel: {
      }
      #expect(actions.allSatisfy { !$0.shortcuts.contains(plainReturn) })
      #expect(actions[1].shortcuts == [KeyboardShortcut(.return, modifiers: .command)])
      #expect(actions[0].shortcuts == [KeyboardShortcut(.escape, modifiers: [])])
      let unread = CloseTabsQuestion(tabs: tabs).actions(isRead: false) { _, _ in
      } cancel: {
      }
      #expect(unread.map(\.isDisabled) == [false] + Array(repeating: true, count: unread.count - 1))
    }
  }

  // MARK: - Where pane windows open.

  @Test func frameNameRemovedOnClose() {
    let manager = PaneWindowManager()
    let worktreeID = WorktreeID("/tmp/repo/wt-frames")
    let kept = PaneID()
    let closed = PaneID()
    let keys = [kept, closed].map { "NSWindow Frame " + PaneWindowManager.frameName(for: $0) }
    defer { for key in keys { UserDefaults.standard.removeObject(forKey: key) } }
    for key in keys { UserDefaults.standard.set("10 10 600 400 0 0 1440 900 ", forKey: key) }

    manager.forgetFrames(for: worktreeID, keeping: [kept, closed])
    #expect(keys.allSatisfy { UserDefaults.standard.object(forKey: $0) != nil })
    manager.forgetFrames(for: worktreeID, keeping: [kept])
    #expect(UserDefaults.standard.object(forKey: keys[0]) != nil)
    #expect(UserDefaults.standard.object(forKey: keys[1]) == nil)
  }

  @Test func offScreenFrameIsMovedIn() {
    let screen = NSRect(x: 0, y: 0, width: 1440, height: 900)
    let visible = NSRect(x: 100, y: 100, width: 600, height: 400)
    #expect(PaneWindowManager.reachable(visible, on: [screen]) == visible)
    // From a display that is gone.
    let gone = NSRect(x: 3_000, y: 1_200, width: 600, height: 400)
    #expect(
      PaneWindowManager.reachable(gone, on: [screen]) == NSRect(x: 840, y: 500, width: 600, height: 400))
    // Its strip is above the screen, so nothing could move it.
    let above = NSRect(x: 100, y: 700, width: 600, height: 400)
    #expect(PaneWindowManager.reachable(above, on: [screen]).maxY == 900)
    #expect(PaneWindowManager.reachable(gone, on: []) == gone)
  }
}
