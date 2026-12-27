import AppKit
import Foundation
import SwiftUI
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

/// What the question before closing tabs says and does, and where pane windows open.
@MainActor
struct CloseTabsQuestionTests {
  private static func agent(
    _ agent: SkillAgent, _ status: ActivityStatus, on surfaceID: UUID = UUID()
  ) -> AgentStatus {
    AgentStatus(agent: agent, surfaceID: surfaceID, state: ActivityState(status))
  }

  private static func tab(_ title: String = "Tab", _ work: TabWork = .none) -> ClosingTab {
    ClosingTab(id: TabID(), title: title, work: work, host: "devbox")
  }

  /// A terminal that has no surface.
  private static func sleeping(_ prepare: (TerminalTabChrome) -> Void = { _ in }) -> TabWork {
    let content = TerminalContent(
      id: ContentID(), makeSurface: { _, _, _ in fatalError("Nothing wakes it.") },
      initialState: TerminalContentState(workingDirectory: nil))
    prepare(content.terminalChrome)
    return content.work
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
    #expect(Self.sleeping() == .asleep)
    let one = CloseTabsQuestion(tabs: [Self.tab("One", .asleep)])
    #expect(one.text == "It is asleep, so Supacode cannot tell whether something is still running in it.")
    // It does not count as idle.
    #expect(CloseTabsQuestion(tabs: [Self.tab("One", .asleep), Self.tab()]).idle.count == 1)
  }

  /// Without asking Ghostty, which sees only a prompt when an agent works in the background.
  @Test func anAgentThatWorksOrWaitsIsWork() {
    let working = Self.agent(.codex, .working)
    #expect(Self.sleeping { $0.agent = working } == .agent(working))
    // Marked as read, it still waits.
    var read = Self.agent(.codex, .idle)
    read.readStatus = .waiting
    #expect(Self.sleeping { $0.agent = read } == .agent(Self.agent(.codex, .waiting, on: read.surfaceID)))
    #expect(Self.sleeping { $0.agent = Self.agent(.codex, .finished) } == .asleep)
  }

  @Test func aScriptIsWorkUntilItEnds() {
    #expect(Self.sleeping { $0.isScriptRunning = true } == .script)
    #expect(Self.sleeping { $0.ending = .endedRightAway(exitCode: 1) } == .none)
    #expect(Self.sleeping { $0.isReadOnly = true } == .none)
  }

  @Test func aLostConnectionMayStillRunOnItsHost() {
    let lost = Self.sleeping {
      $0.ending = .connectionLost(since: Date(timeIntervalSince1970: 0))
      $0.agent = Self.agent(.codex, .working)
    }
    #expect(lost == .connectionLost)
    #expect(Self.tab("One", lost).summary == "May still be running on devbox")
    #expect(CloseTabsQuestion(tabs: [Self.tab("One", lost), Self.tab()]).idle.count == 1)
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

  @Test func aSplitThatKeepsTheFocusLeavesTheKeyboard() {
    let focused = PaneID()
    let new = PaneID()
    #expect(!PaneWindowManager.takesKeyboard(new, focused: focused, known: [focused]))
    #expect(PaneWindowManager.takesKeyboard(new, focused: new, known: [focused]))
    // Moved to its own window by the person.
    #expect(PaneWindowManager.takesKeyboard(new, focused: focused, known: [focused, new]))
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
