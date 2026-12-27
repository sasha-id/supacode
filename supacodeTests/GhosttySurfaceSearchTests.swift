import AppKit
import Clocks
import ConcurrencyExtras
import DependenciesTestSupport
import GhosttyKit
import IdentifiedCollections
import SwiftUI
import Testing

@testable import supacode

@MainActor
@Suite(.serialized)
struct GhosttySurfaceSearchTests {
  @MainActor
  private final class Recorder {
    var actions: [String] = []
  }

  private func makeSearch(clock: TestClock<Duration>, recorder: Recorder) -> GhosttySurfaceSearch {
    GhosttySurfaceSearch(clock: clock) { recorder.actions.append($0) }
  }

  private func settle() async {
    await Task.megaYield()
  }

  // MARK: - Needle.

  @Test func typingSendsOnlyTheLatestNeedle() async {
    let clock = TestClock()
    let recorder = Recorder()
    let search = makeSearch(clock: clock, recorder: recorder)

    search.search(for: "n")
    await settle()
    await clock.advance(by: .milliseconds(200))
    search.search(for: "ne")
    await settle()
    await clock.advance(by: .milliseconds(200))
    #expect(recorder.actions.isEmpty)
    #expect(search.needle == "ne")

    search.search(for: "nee")
    await settle()
    #expect(recorder.actions == ["search:nee"])
    await clock.advance(by: .seconds(1))
    #expect(recorder.actions == ["search:nee"])
  }

  /// The bar shows no count while the typed text waits, as the count is that of the text before.
  @Test func theCountOfTheTextBeforeIsKnownAsOld() async {
    let clock = TestClock()
    let search = makeSearch(clock: clock, recorder: Recorder())
    search.search(for: "error")
    await settle()
    search.report(total: 16)
    #expect(search.pendingSearch == nil)

    search.search(for: "ok")
    #expect(search.pendingSearch != nil)
    await settle()
    await clock.advance(by: .milliseconds(300))
    await settle()
    #expect(search.pendingSearch == nil)
    #expect(search.total == nil)
  }

  @Test func shortNeedleIsSentAfterAPauseAndAClearedOneAtOnce() async {
    let clock = TestClock()
    let recorder = Recorder()
    let search = makeSearch(clock: clock, recorder: recorder)

    search.search(for: "ok")
    await settle()
    await clock.advance(by: .milliseconds(300))
    await settle()
    #expect(recorder.actions == ["search:ok"])

    search.search(for: "")
    await settle()
    #expect(recorder.actions == ["search:ok", "search:"])
  }

  /// Return and the menu's Find Next both land on what was typed, not on the
  /// needle before it. Ghostty drops a step taken before it has a match, so the
  /// last one waits for the first match and is taken once.
  @Test func navigatingBeforeTheFirstMatchWaitsForIt() {
    let recorder = Recorder()
    let search = makeSearch(clock: TestClock(), recorder: recorder)

    search.search(for: "ok")
    search.navigate(.next)
    search.navigate(.previous)
    search.report(total: 0)
    #expect(recorder.actions == ["search:ok"])

    search.report(total: 1)
    search.report(total: 2)
    #expect(recorder.actions == ["search:ok", "navigate_search:previous"])
    search.navigate(.next)
    #expect(recorder.actions.last == "navigate_search:next")
  }

  @Test func aNewNeedleDoesNotNavigateOnThePreviousCount() async {
    let recorder = Recorder()
    let search = makeSearch(clock: TestClock(), recorder: recorder)
    search.search(for: "needle")
    await settle()
    search.report(total: 7)

    // Ghostty ignores ASCII case and stays silent, so the count still holds.
    search.search(for: "NEEDLE")
    await settle()
    #expect(search.total == 7)

    search.search(for: "ok")
    search.navigate(.next)
    #expect(search.total == nil)
    #expect(recorder.actions == ["search:needle", "search:NEEDLE", "search:ok"])
    search.report(total: 1)
    #expect(recorder.actions.last == "navigate_search:next")
  }

  @Test(arguments: ["needle changes", "search ends", "no match"])
  func aWaitingStepIsDropped(when reason: String) async {
    let clock = TestClock()
    let recorder = Recorder()
    let search = makeSearch(clock: clock, recorder: recorder)
    search.search(for: "ok")
    search.navigate(.next)
    search.report(total: 0)

    switch reason {
    case "needle changes": search.search(for: "other")
    case "search ends": search.cancelPending()
    default:
      await settle()
      await clock.advance(by: .seconds(1))
    }
    await settle()
    search.report(total: 1)
    #expect(!recorder.actions.contains("navigate_search:next"))
  }

  /// Ghostty wraps itself. One step per match blocked the main thread for
  /// seconds in a long scrollback.
  @Test func navigatingAtEitherEndIsOneStep() {
    let recorder = Recorder()
    let search = makeSearch(clock: TestClock(), recorder: recorder)
    search.report(total: 10_000)

    search.selected = 9_999
    search.navigate(.next)
    search.selected = 0
    search.navigate(.previous)
    #expect(recorder.actions == ["navigate_search:next", "navigate_search:previous"])
  }

  // MARK: - Bridge.

  private func send(_ tag: ghostty_action_tag_e, to bridge: GhosttySurfaceBridge) {
    var action = ghostty_action_s()
    action.tag = tag
    _ = bridge.handleAction(target: ghostty_target_s(), action: action)
  }

  private func sendStart(_ needle: String, to bridge: GhosttySurfaceBridge) {
    needle.withCString { pointer in
      var action = ghostty_action_s()
      action.tag = GHOSTTY_ACTION_START_SEARCH
      action.action.start_search = ghostty_action_start_search_s(needle: pointer)
      _ = bridge.handleAction(target: ghostty_target_s(), action: action)
    }
  }

  private func sendTotal(_ total: Int, to bridge: GhosttySurfaceBridge) {
    var action = ghostty_action_s()
    action.tag = GHOSTTY_ACTION_SEARCH_TOTAL
    action.action.search_total.total = total
    _ = bridge.handleAction(target: ghostty_target_s(), action: action)
  }

  /// Ghostty reports counts only when they change, so a second ⌘F that dropped
  /// them left the bar without a count.
  @Test func findAgainKeepsTheCountAndAsksForTheKeyboard() throws {
    let bridge = GhosttySurfaceBridge(clock: TestClock())
    sendStart("needle", to: bridge)
    let search = try #require(bridge.state.search)
    sendTotal(7, to: bridge)
    search.wantsFocus = false

    sendStart("", to: bridge)
    #expect(bridge.state.search === search)
    #expect(search.needle == "needle")
    #expect(search.total == 7)
    #expect(search.wantsFocus)

    // Use Selection for Find on the same text.
    sendStart("needle", to: bridge)
    #expect(search.total == 7)
  }

  @Test func aLateCountDoesNotOutliveTheSearch() {
    let bridge = GhosttySurfaceBridge(clock: TestClock())
    sendStart("", to: bridge)
    sendTotal(7, to: bridge)
    send(GHOSTTY_ACTION_END_SEARCH, to: bridge)
    sendTotal(8, to: bridge)
    #expect(bridge.state.search == nil)

    sendStart("", to: bridge)
    #expect(bridge.state.search?.needle.isEmpty == true)
    #expect(bridge.state.search?.total == nil)
  }

  /// A needle still waiting when Escape ends the search would restart it with
  /// no bar on screen, leaving highlights nobody can remove.
  @Test func endingTheSearchDropsAPendingNeedle() async throws {
    let clock = TestClock()
    let view = makeSurfaceView()
    defer { view.closeSurface() }
    let bridge = GhosttySurfaceBridge(clock: clock)
    bridge.surfaceView = view
    sendStart("", to: bridge)
    // Held as the bar on screen would: a deallocated search sends nothing anyway.
    let search = try #require(bridge.state.search)
    search.search(for: "ok")
    await settle()
    send(GHOSTTY_ACTION_END_SEARCH, to: bridge)
    await clock.advance(by: .seconds(1))
    await settle()
    withExtendedLifetime(search) {
      #expect(view.recordedBindingActions.isEmpty)
    }
  }

  // MARK: - Keyboard focus.

  private final class KeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
  }

  private final class FocusableView: NSView {
    override var acceptsFirstResponder: Bool { true }
  }

  private func makeSurfaceView(id: UUID = UUID()) -> GhosttySurfaceView {
    GhosttySurfaceView(
      id: id,
      runtime: GhosttyRuntime(
        configResolutionPlan: .init(loadUserDefaultFiles: false, loadSupacodeUserConfig: false)),
      workingDirectory: nil, command: "/bin/cat", disableShellIntegration: true,
      initialGeometry: .fallback, context: GHOSTTY_SURFACE_CONTEXT_WINDOW)
  }

  /// A window holding the bar and a stand-in for the terminal beneath it.
  private func mount(
    _ view: GhosttySurfaceView, _ search: GhosttySurfaceSearch
  ) -> (window: NSWindow, terminal: NSView) {
    let window = KeyWindow(
      contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
      styleMask: .borderless, backing: .buffered, defer: false)
    window.isReleasedWhenClosed = false
    let content = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
    let terminal = FocusableView(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
    let bar = NSHostingView(rootView: TerminalFindBar(surfaceView: view, search: search))
    bar.frame = NSRect(x: 0, y: 300, width: 600, height: 100)
    content.addSubview(terminal)
    content.addSubview(bar)
    window.contentView = content
    return (window, terminal)
  }

  private func field(in view: NSView) -> FindTextField? {
    if let field = view as? FindTextField { return field }
    return view.subviews.lazy.compactMap { field(in: $0) }.first
  }

  private func wait(in window: NSWindow, until condition: () -> Bool) async {
    let deadline = ContinuousClock.now + HangGuard.duration
    while ContinuousClock.now < deadline, !condition() {
      window.contentView?.layoutSubtreeIfNeeded()
      await withCheckedContinuation { continuation in
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(10)) { continuation.resume() }
      }
    }
  }

  /// The bug behind most complaints: every new match re-focused the find field,
  /// so output from an agent pulled the keyboard out of the terminal.
  @Test(.dependencies) func aNewCountLeavesTheKeyboardInTheTerminal() async throws {
    let view = makeSurfaceView()
    defer { view.closeSurface() }
    let search = makeSearch(clock: TestClock(), recorder: Recorder())
    let (window, terminal) = mount(view, search)
    defer { window.contentView = nil }
    await wait(in: window) { window.firstResponder is NSTextView }
    #expect(window.firstResponder is NSTextView, "Opening the bar takes the keyboard once.")
    let field = try #require(window.contentView.flatMap { self.field(in: $0) })

    window.makeFirstResponder(terminal)
    search.report(total: 4)
    // The needle reaching the field proves the bar was redrawn.
    search.search(for: "needle")
    await wait(in: window) { field.stringValue == "needle" }
    #expect(field.stringValue == "needle")
    #expect(window.firstResponder === terminal)

    search.wantsFocus = true
    await wait(in: window) { window.firstResponder is NSTextView }
    let editor = try #require(window.firstResponder as? NSTextView)
    #expect(editor.selectedRange() == NSRange(location: 0, length: 6), "Find again selects the text.")
  }

  @Test(.dependencies) func aNewCountKeepsTextAnInputMethodIsComposing() async throws {
    let view = makeSurfaceView()
    defer { view.closeSurface() }
    let search = makeSearch(clock: TestClock(), recorder: Recorder())
    let (window, _) = mount(view, search)
    defer { window.contentView = nil }
    await wait(in: window) { window.firstResponder is NSTextView }
    let editor = try #require(window.firstResponder as? NSTextView)

    editor.setMarkedText(
      "に", selectedRange: NSRange(location: 1, length: 0),
      replacementRange: NSRange(location: NSNotFound, length: 0))
    search.report(total: 4)
    // Give the bar its redraw; there is no visible sign to wait for.
    var turns = 0
    await wait(in: window) {
      turns += 1
      return turns > 20
    }
    #expect(editor.hasMarkedText())
    #expect(editor.string == "に")
  }

  /// Clicking into another pane's bar focuses that pane, so ⌘G and ⌘W act on it,
  /// and the auto-focus that follows leaves the keyboard in the field.
  @Test(.dependencies) func aFocusedFindFieldFocusesItsPaneAndKeepsTheKeyboard() async throws {
    let contentID = ContentID()
    let view = makeSurfaceView(id: contentID.rawValue)
    var focusChanges: [Bool] = []
    let runtime = ContentRuntime()
    let content = TerminalContent(
      id: contentID,
      makeSurface: { _, _, _ in .init(view: view, usesZmx: false) },
      initialState: TerminalContentState(workingDirectory: nil))
    _ = runtime.provision(content, at: .fallback)
    defer { content.tearDown() }
    view.onFocusChange = { focusChanges.append($0) }
    let search = makeSearch(clock: TestClock(), recorder: Recorder())
    let (window, terminal) = mount(view, search)
    terminal.addSubview(view)
    defer { window.contentView = nil }
    await wait(in: window) { window.firstResponder is NSTextView }
    #expect(!view.mayTakeKeyboard(isLate: false))
    #expect(focusChanges == [true])

    let paneID = PaneID()
    let tabID = TabID(rawValue: contentID.rawValue)
    let tab = TabItem(id: tabID, title: "Tab", content: content.snapshot())
    let layout = PaneLayout(
      tree: SplitTree(view: paneID),
      panes: [Pane(id: paneID, tabs: [tab], selectedTabID: tabID)],
      focusedPaneID: paneID)
    let host = WorktreeContentHost(
      worktree: Worktree(
        id: WorktreeID("/tmp/repo/wt-find"), name: "wt-find", detail: "",
        workingDirectory: URL(filePath: "/tmp/repo/wt-find"), repositoryRootURL: URL(filePath: "/tmp/repo")),
      runtime: runtime, clock: ContinuousClock(), runSetupScript: false)
    host.layout = { layout }
    host.focusSelectedTab()
    await settle()
    #expect(!view.mayTakeKeyboard(isLate: false))
  }
}
