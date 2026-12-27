import AppKit
import ConcurrencyExtras
import Dependencies
import DependenciesTestSupport
import Foundation
import GhosttyKit
import IdentifiedCollections
import Sharing
import SupacodeSettingsShared
import Testing

@testable import supacode

@MainActor
struct WorktreeContentHostTests {
  private func makeWorktree(id: String = "/tmp/repo/wt-host") -> Worktree {
    Worktree(
      id: WorktreeID(id),
      name: URL(fileURLWithPath: id).lastPathComponent,
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: id),
      repositoryRootURL: URL(fileURLWithPath: "/tmp/repo")
    )
  }

  private func singleTabLayout(contentID: UUID) -> PaneLayout {
    let paneID = PaneID()
    let tabID = TabID(rawValue: contentID)
    return PaneLayout(
      tree: SplitTree(view: paneID),
      panes: [
        Pane(
          id: paneID,
          tabs: [
            TabItem(
              id: tabID,
              title: "Tab",
              content: ContentSnapshot(
                id: ContentID(rawValue: contentID),
                state: .terminal(TerminalContentState(workingDirectory: nil))
              )
            )
          ],
          selectedTabID: tabID
        )
      ],
      focusedPaneID: paneID
    )
  }

  private func makeHost(layout: PaneLayout?, runtime: ContentRuntime = ContentRuntime()) -> WorktreeContentHost {
    let host = WorktreeContentHost(
      worktree: makeWorktree(),
      runtime: runtime,
      clock: ContinuousClock(),
      runSetupScript: false
    )
    host.layout = { layout }
    return host
  }

  private func append(_ titles: some Sequence<String>, to host: WorktreeContentHost, surfaceID: UUID) {
    withDependencies {
      $0.date = .constant(Date(timeIntervalSince1970: 0))
    } operation: {
      for title in titles {
        host.appendNotification(title: title, body: "body", surfaceID: surfaceID)
      }
    }
  }

  private func makeSurfaceView(id: UUID) -> GhosttySurfaceView {
    GhosttySurfaceView(
      id: id,
      runtime: GhosttyRuntime(),
      workingDirectory: nil,
      initialGeometry: .fallback,
      context: GHOSTTY_SURFACE_CONTEXT_TAB
    )
  }

  private func makeContent(_ view: GhosttySurfaceView, usesZmx: Bool = false) -> TerminalContent {
    TerminalContent(
      id: ContentID(rawValue: view.id),
      makeSurface: { _, _, _ in .init(view: view, usesZmx: usesZmx) },
      initialState: TerminalContentState(workingDirectory: nil)
    )
  }

  @Test func contextMenuSplitsTheClickedTerminalAndIgnoresTerminalBindings() throws {
    let view = makeSurfaceView(id: UUID())
    let content = makeContent(view)
    let runtime = ContentRuntime()
    // Another terminal holds the focus; the menu must still act on its own.
    let host = makeHost(layout: singleTabLayout(contentID: UUID()), runtime: runtime)
    #expect(runtime.provision(content, at: .fallback))
    defer { runtime.remove(content.id, tombstone: false) }
    LayoutSurfaceConduit(host: host, runtime: runtime, handleUnexpectedZmxClose: { _ in })
      .wire(view, contentID: content.id)
    var actions: [LayoutFeature.Action] = []
    host.sendLayoutAction = { actions.append($0) }

    var binding = ghostty_action_s(tag: GHOSTTY_ACTION_NEW_SPLIT, action: .init())
    binding.action.new_split = GHOSTTY_SPLIT_DIRECTION_RIGHT
    #expect(view.bridge.handleAction(target: ghostty_target_s(), action: binding))
    #expect(actions.isEmpty)

    let menu = view.makeContextMenu(hasSelection: false)
    for title in ["Split Right", "Split Down"] {
      menu.performActionForItem(at: try #require(menu.items.firstIndex { $0.title == title }))
    }
    #expect(
      actions == [.right, .down].map { .contentRequestedSplit(content: content.id, direction: $0) })
  }

  @Test func contextMenuRenamesTheClickedTerminalsTab() throws {
    let view = makeSurfaceView(id: UUID())
    let content = makeContent(view)
    let runtime = ContentRuntime()
    let host = makeHost(layout: singleTabLayout(contentID: view.id), runtime: runtime)
    #expect(runtime.provision(content, at: .fallback))
    defer { runtime.remove(content.id, tombstone: false) }
    LayoutSurfaceConduit(host: host, runtime: runtime, handleUnexpectedZmxClose: { _ in })
      .wire(view, contentID: content.id)
    var actions: [LayoutFeature.Action] = []
    host.sendLayoutAction = { actions.append($0) }

    let item = try #require(view.makeContextMenu(hasSelection: false).item(withTitle: "Rename Tab…"))
    #expect(item.target === view)
    #expect(item.isEnabled)
    // Ghostty answers the item's binding with this action.
    var prompt = ghostty_action_s(tag: GHOSTTY_ACTION_PROMPT_TITLE, action: .init())
    prompt.action.prompt_title = GHOSTTY_PROMPT_TITLE_SURFACE
    _ = view.bridge.handleAction(target: ghostty_target_s(), action: prompt)
    #expect(actions == [.beginTabRename(id: TabID(rawValue: view.id))])
  }

  /// A zmx client that ends says nothing about its session: a dead one closes the
  /// tab, and one that lives on is attached again with its agent still asking.
  @Test(arguments: [false, true]) func aProcessThatExitsTakesItsReportedStatusAlong(_ usesZmx: Bool) {
    let view = makeSurfaceView(id: UUID())
    let content = makeContent(view, usesZmx: usesZmx)
    let runtime = ContentRuntime()
    let host = makeHost(layout: singleTabLayout(contentID: view.id), runtime: runtime)
    #expect(runtime.provision(content, at: .fallback))
    defer { runtime.remove(content.id, tombstone: false) }
    LayoutSurfaceConduit(host: host, runtime: runtime, handleUnexpectedZmxClose: { _ in })
      .wire(view, contentID: content.id)
    var reports: [ProgramStatusReport] = []
    host.onProgramStatus = { reports.append($1) }

    let working = ProgramStatusReport(state: .working, agent: .codex)
    view.bridge.onProgramStatus?(working)
    let exit = ghostty_action_s(tag: GHOSTTY_ACTION_SHOW_CHILD_EXITED, action: .init())
    _ = view.bridge.handleAction(target: ghostty_target_s(), action: exit)
    #expect(reports == (usesZmx ? [working] : [working, .clear]))
  }

  @Test func progressIsToldAgainAfterABusyTabClosed() {
    let views = [makeSurfaceView(id: UUID()), makeSurfaceView(id: UUID())]
    let runtime = ContentRuntime()
    for view in views {
      #expect(runtime.provision(makeContent(view), at: .fallback))
      view.bridge.state.progressState = GHOSTTY_PROGRESS_STATE_INDETERMINATE
    }
    defer { for view in views { runtime.remove(ContentID(rawValue: view.id), tombstone: false) } }
    let host = makeHost(layout: singleTabLayout(contentID: views[0].id), runtime: runtime)
    var statuses: [WorktreeTaskStatus] = []
    host.onTaskStatusChanged = { statuses.append($0) }
    host.reconcileContentLifecycle()
    host.updateRunningState(for: TabID(rawValue: views[0].id))

    let empty = PaneLayout()
    host.layout = { empty }
    host.reconcileContentLifecycle()
    let next = singleTabLayout(contentID: views[1].id)
    host.layout = { next }
    host.updateRunningState(for: TabID(rawValue: views[1].id))

    #expect(statuses == [.running, .idle, .running])
  }

  @Test func submittedInputIsPastedThenReturnIsPressedOutsideThePaste() {
    let view = makeSurfaceView(id: UUID())
    let content = makeContent(view)
    let runtime = ContentRuntime()
    let host = makeHost(layout: singleTabLayout(contentID: view.id), runtime: runtime)
    #expect(runtime.provision(content, at: .fallback))
    defer { runtime.remove(content.id, tombstone: false) }

    host.focusAndInsertText("typed")
    host.focusAndInsertText("run the tests", submit: true)

    #expect(view.recordedBindingActions == ["paste:typed", "paste:run the tests", "text:\\r"])
  }

  @Test func sentInputInBackgroundIsSubmittedWithoutSelectingTheTab() {
    let view = makeSurfaceView(id: UUID())
    view.hasRunningProgramForTesting = true
    let content = makeContent(view)
    let runtime = ContentRuntime()
    let host = makeHost(layout: singleTabLayout(contentID: view.id), runtime: runtime)
    #expect(runtime.provision(content, at: .fallback))
    defer { runtime.remove(content.id, tombstone: false) }
    var actions: [LayoutFeature.Action] = []
    host.sendLayoutAction = { actions.append($0) }
    let tabID = TabID(rawValue: view.id)

    #expect(host.sendInput("run the tests", toTab: tabID, focusing: false) == .delivered)

    #expect(view.recordedBindingActions == ["paste:run the tests", "text:\\r"])
    #expect(actions == [.wakeTab(id: tabID)])
  }

  @Test func sentInputNeverOvertakesInputLatchedDuringAWake() {
    let view = makeSurfaceView(id: UUID())
    view.hasRunningProgramForTesting = true
    let content = makeContent(view)
    let runtime = ContentRuntime()
    let host = makeHost(layout: singleTabLayout(contentID: view.id), runtime: runtime)
    host.setWorktreeSelected(true)
    host.focusAndInsertText("first", submit: true)
    // The wake lands, but the focus claim that delivers the held input still waits.
    #expect(runtime.provision(content, at: .fallback))
    defer { runtime.remove(content.id, tombstone: false) }

    #expect(host.sendInput("second", toTab: TabID(rawValue: view.id), focusing: false) == .delivered)

    #expect(view.recordedBindingActions == ["paste:first", "text:\\r", "paste:second", "text:\\r"])
  }

  @Test func sentInputToATerminalWithoutARunningProgramFails() {
    let view = makeSurfaceView(id: UUID())
    let content = makeContent(view)
    let runtime = ContentRuntime()
    let host = makeHost(layout: singleTabLayout(contentID: view.id), runtime: runtime)
    #expect(runtime.provision(content, at: .fallback))
    defer { runtime.remove(content.id, tombstone: false) }
    // No Ghostty surface is left, with or without a display.
    view.closeSurface()

    #expect(host.sendInput("ls", toTab: TabID(rawValue: view.id), focusing: false) == .programEnded)
    #expect(view.recordedBindingActions.isEmpty)
  }

  @Test func sentInputToAHibernatedTabWakesItWithoutTypingOrShowingIt() {
    let contentID = UUID()
    let host = makeHost(layout: singleTabLayout(contentID: contentID))
    var actions: [LayoutFeature.Action] = []
    host.sendLayoutAction = { actions.append($0) }
    let tabID = TabID(rawValue: contentID)

    #expect(host.sendInput("run the tests", toTab: tabID, focusing: false) == .waking)

    #expect(actions == [.wakeTab(id: tabID)])
  }

  @Test func sentInputToAReadOnlyOrMissingTabTypesNothing() {
    let view = makeSurfaceView(id: UUID())
    let content = makeContent(view)
    let runtime = ContentRuntime()
    let host = makeHost(layout: singleTabLayout(contentID: view.id), runtime: runtime)
    #expect(runtime.provision(content, at: .fallback))
    defer { runtime.remove(content.id, tombstone: false) }
    view.enableReadOnly()
    let recorded = view.recordedBindingActions

    #expect(host.sendInput("ls", toTab: TabID(rawValue: view.id), focusing: false) == .readOnly)
    #expect(host.sendInput("ls", toTab: TabID(rawValue: UUID()), focusing: false) == .noTerminal)
    #expect(view.recordedBindingActions == recorded)
  }

  @Test func inputLatchedDuringAWakeKeepsItsOrderAndSubmits() {
    let view = makeSurfaceView(id: UUID())
    let content = makeContent(view)
    let runtime = ContentRuntime()
    let host = makeHost(layout: singleTabLayout(contentID: view.id), runtime: runtime)
    host.setWorktreeSelected(true)
    host.focusAndInsertText("a")
    host.focusAndInsertText("b", submit: true)
    host.focusAndInsertText("c")
    host.focusAndInsertText("d")

    // The wake lands: the surface exists, in a key window.
    #expect(runtime.provision(content, at: .fallback))
    let window = AlwaysKeyWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: .borderless, backing: .buffered, defer: true)
    window.contentView = view
    defer {
      window.contentView = nil
      runtime.remove(content.id, tombstone: false)
    }
    host.applySurfaceActivity()

    #expect(view.recordedBindingActions == ["paste:ab", "text:\\r", "paste:cd"])
  }

  @Test func laterInputNeverOvertakesInputLatchedDuringAWake() {
    let view = makeSurfaceView(id: UUID())
    let content = makeContent(view)
    let runtime = ContentRuntime()
    let host = makeHost(layout: singleTabLayout(contentID: view.id), runtime: runtime)
    host.setWorktreeSelected(true)
    host.focusAndInsertText("first", submit: true)
    // The wake lands before its window is key, so the focus claim still waits.
    #expect(runtime.provision(content, at: .fallback))
    host.applySurfaceActivity()
    host.focusAndInsertText("second", submit: true)

    let window = AlwaysKeyWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: .borderless, backing: .buffered, defer: true)
    window.contentView = view
    defer {
      window.contentView = nil
      runtime.remove(content.id, tombstone: false)
    }
    host.applySurfaceActivity()

    #expect(view.recordedBindingActions == ["paste:first", "text:\\r", "paste:second", "text:\\r"])
  }

  /// Double-clicking a sleeping tab selects it, which asks for the keyboard, and then opens its rename field.
  @Test func aLateFocusLeavesTheKeyboardInATextField() async throws {
    let view = makeSurfaceView(id: UUID())
    let content = makeContent(view)
    let runtime = ContentRuntime()
    let host = makeHost(layout: singleTabLayout(contentID: view.id), runtime: runtime)
    host.setWorktreeSelected(true)
    host.focusSelectedTab()
    #expect(host.pendingFocusClaim)

    let window = AlwaysKeyWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: .borderless, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let root = try #require(window.contentView)
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
    root.addSubview(field)
    #expect(window.makeFirstResponder(field))

    // The wake lands.
    #expect(runtime.provision(content, at: .fallback))
    root.addSubview(view)
    defer {
      window.contentView = nil
      runtime.remove(content.id, tombstone: false)
    }
    host.applySurfaceActivity()
    await Task.megaYield()
    #expect(!host.pendingFocusClaim)
    #expect((window.firstResponder as? NSTextView)?.delegate === field)

    // Asked for now, the terminal takes it.
    host.focusSelectedTab()
    await Task.megaYield()
    #expect(window.firstResponder === view)
  }

  /// ⌘T in a pane's own window while the main window shows another worktree.
  @Test(arguments: [false, true]) func aPaneWindowGetsTheKeyboardWithoutItsWorktreeSelected(
    _ isTypingInAField: Bool
  ) async throws {
    let view = makeSurfaceView(id: UUID())
    let content = makeContent(view)
    let runtime = ContentRuntime()
    let layout = singleTabLayout(contentID: view.id)
    let host = makeHost(layout: layout, runtime: runtime)
    host.focusSelectedTab()

    let window = AlwaysKeyWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: .borderless, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let root = try #require(window.contentView)
    let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
    root.addSubview(field)
    if isTypingInAField { #expect(window.makeFirstResponder(field)) }
    #expect(runtime.provision(content, at: .fallback))
    root.addSubview(view)
    defer {
      window.contentView = nil
      runtime.remove(content.id, tombstone: false)
    }

    // In the main window's tree it stays without the keyboard.
    host.applySurfaceActivity()
    await Task.megaYield()
    #expect(host.pendingFocusClaim)
    #expect(window.firstResponder !== view)

    host.windowedPaneIDs = { Set(layout.panes.ids) }
    host.applySurfaceActivity()
    await Task.megaYield()
    #expect(!host.pendingFocusClaim)
    #expect((window.firstResponder === view) == !isTypingInAField)
  }

  /// Every structural layout change runs this, so a tab must not cost a search through all tabs.
  @Test func lifecycleReconcileReadsTheLayoutEquallyOftenForAnyNumberOfTabs() {
    func reads(tabCount: Int) -> Int {
      let tabs = (0..<tabCount).map { index in
        TabItem(
          id: TabID(), title: "Tab \(index)",
          content: ContentSnapshot(
            id: ContentID(),
            state: .terminal(TerminalContentState(workingDirectory: nil, launch: LaunchOverride(bypassZmx: true)))))
      }
      let paneID = PaneID()
      let layout = PaneLayout(
        tree: SplitTree(view: paneID),
        panes: [Pane(id: paneID, tabs: IdentifiedArray(uniqueElements: tabs), selectedTabID: tabs[0].id)],
        focusedPaneID: paneID)
      let host = makeHost(layout: layout)
      host.reconcileContentLifecycle()
      var reads = 0
      host.layout = {
        reads += 1
        return layout
      }
      host.reconcileContentLifecycle()
      return reads
    }
    #expect(reads(tabCount: 40) == reads(tabCount: 2))
  }

  /// A new tab opened while Find is in use: that find bar goes with its own tab.
  @Test func aLateFocusTakesTheKeyboardFromTheFindBarOfAnotherTerminal() throws {
    let view = makeSurfaceView(id: UUID())
    let other = makeSurfaceView(id: UUID())
    let window = AlwaysKeyWindow(
      contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
      styleMask: .borderless, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    let root = try #require(window.contentView)
    let find = FindTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
    for subview in [view, other, find] { root.addSubview(subview) }
    defer {
      window.contentView = nil
      view.closeSurface()
      other.closeSurface()
    }
    find.surfaceView = other
    #expect(window.makeFirstResponder(find))
    #expect(view.mayTakeKeyboard(isLate: true))
    #expect(!other.mayTakeKeyboard(isLate: true))
    #expect(!other.mayTakeKeyboard(isLate: false))
  }

  /// Key without being ordered in, so a focus claim resolves off screen.
  private final class AlwaysKeyWindow: NSWindow {
    override var isKeyWindow: Bool { true }
  }

  @Test(.dependencies) func retentionTrimKeepsTheNewestUnread() {
    let surfaceID = UUID()
    let host = makeHost(layout: singleTabLayout(contentID: surfaceID))
    host.registerSurfaceState(for: surfaceID)

    append((0...200).map { "N\($0)" }, to: host, surfaceID: surfaceID)

    #expect(host.notifications.count == 200)
    // Every entry is unread, so the OLDEST drops and the newest survives.
    #expect(host.notifications.first?.title == "N200")
    #expect(!host.notifications.contains { $0.title == "N0" })
  }

  @Test(.dependencies) func retentionTrimDropsReadBeforeUnreadRegardlessOfAge() throws {
    let surfaceID = UUID()
    let host = makeHost(layout: singleTabLayout(contentID: surfaceID))
    host.registerSurfaceState(for: surfaceID)

    append((0...199).map { "N\($0)" }, to: host, surfaceID: surfaceID)
    let read = try #require(host.notifications.first { $0.title == "N50" })
    host.markNotificationsRead(ids: [read.id])
    append(["N200"], to: host, surfaceID: surfaceID)

    #expect(host.notifications.count == 200)
    // The read entry goes first, even though older unread entries exist.
    #expect(!host.notifications.contains { $0.title == "N50" })
    #expect(host.notifications.contains { $0.title == "N0" })
    #expect(host.notifications.first?.title == "N200")
  }

  @Test(.dependencies) func dismissingReadNotificationsKeepsUnreadOnes() throws {
    let surfaceID = UUID()
    let host = makeHost(layout: singleTabLayout(contentID: surfaceID))
    host.registerSurfaceState(for: surfaceID)
    append(["Read", "Unread"], to: host, surfaceID: surfaceID)
    let read = try #require(host.notifications.first { $0.title == "Read" })
    host.markNotificationsRead(ids: [read.id])

    host.dismissReadNotifications(ofSurfaces: [UUID()])
    #expect(host.notifications.count == 2)
    host.dismissReadNotifications(ofSurfaces: [surfaceID])
    #expect(host.notifications.map(\.title) == ["Unread"])
    #expect(host.surfaceStates[surfaceID]?.unseenNotificationCount == 1)
  }

  @Test(.dependencies) func unseenCounterCountsFromRegistrationAtProvision() {
    let surfaceID = UUID()
    let host = makeHost(layout: singleTabLayout(contentID: surfaceID))
    // Provision-time registration: without it the increment would no-op.
    host.registerSurfaceState(for: surfaceID)

    append(["Ping"], to: host, surfaceID: surfaceID)

    #expect(host.surfaceStates[surfaceID]?.unseenNotificationCount == 1)
    #expect(host.hasUnseenNotification)
  }

  @Test(.dependencies) func blockingScriptCompletionLocksTheTabChrome() {
    let surfaceID = UUID()
    let tabID = TabID(rawValue: surfaceID)
    let runtime = ContentRuntime()
    let content = ChromeTabContent(id: ContentID(rawValue: surfaceID))
    #expect(runtime.provision(content, at: .fallback))
    let host = makeHost(layout: singleTabLayout(contentID: surfaceID), runtime: runtime)

    host.trackBlockingScript(kind: .archive, tabID: tabID, launchDirectory: nil)
    #expect(content.terminalChrome.isReadOnly == false)

    host.handleBlockingScriptCommandFinished(tabID: tabID, exitCode: 0)
    #expect(content.terminalChrome.isReadOnly)

    // Re-running the script unlocks the parked shell's replacement.
    host.trackBlockingScript(kind: .archive, tabID: tabID, launchDirectory: nil)
    #expect(content.terminalChrome.isReadOnly == false)
  }

  @Test(.dependencies) func aRunningScriptHasItsNameAndStart() {
    let surfaceID = UUID()
    let host = makeHost(layout: singleTabLayout(contentID: surfaceID))
    let script = ScriptDefinition(kind: .custom, name: "Deploy", command: "deploy")
    let before = Date.now
    host.trackBlockingScript(kind: .script(script), tabID: TabID(rawValue: surfaceID), launchDirectory: nil)

    let running = host.currentProjection().runningScripts
    #expect(running.map(\.name) == ["Deploy"])
    #expect(running.first?.startedAt.map { $0 >= before } == true)
    // Not read anew from the clock: an unchanged projection must stay equal.
    #expect(host.currentProjection().runningScripts == running)
  }

  @Test(.dependencies) func aReportedTitleLandsOnTheChromeWithoutTouchingTheLayout() {
    let surfaceID = UUID()
    let contentID = ContentID(rawValue: surfaceID)
    let runtime = ContentRuntime()
    let content = ChromeTabContent(id: contentID)
    #expect(runtime.provision(content, at: .fallback))
    let host = makeHost(layout: singleTabLayout(contentID: surfaceID), runtime: runtime)
    var sentLayoutActions = 0
    host.sendLayoutAction = { _ in sentLayoutActions += 1 }

    host.updateReportedTitle(for: contentID, title: "claude")

    #expect(content.terminalChrome.reportedTitle == "claude")
    // The whole point: a title storm never reaches the store.
    #expect(sentLayoutActions == 0)
  }

  @Test func theFocusedContentReclaimsFirstResponderOnlyWhileSelected() {
    let surfaceID = UUID()
    let host = makeHost(layout: singleTabLayout(contentID: surfaceID))

    host.isSelected = { true }
    #expect(host.shouldClaimFocus(surfaceID))

    // A deselected worktree keeps its tree mounted, so a remount inside it must
    // not pull first responder off the worktree on screen.
    host.isSelected = { false }
    #expect(!host.shouldClaimFocus(surfaceID))
  }

  @Test func dormantContentKeepsHiddenReportsWithoutPublishingUntilWorktreeReveal() {
    let id = ContentID()
    let runtime = ContentRuntime()
    let content = ChromeTabContent(id: id)
    _ = runtime.provision(content, at: .fallback)
    let host = makeHost(layout: singleTabLayout(contentID: id.rawValue), runtime: runtime)
    host.setWorktreeSelected(true)
    host.updateReportedTitle(for: id, title: "Visible")
    host.setWorktreeSelected(false)
    host.updateReportedTitle(for: id, title: "Hidden")
    #expect(content.terminalChrome.presentedTitle == "Visible")
    #expect(content.terminalChrome.reportedTitle == "Hidden")
    host.setWorktreeSelected(true)
    #expect(content.terminalChrome.presentedTitle == "Hidden")
  }

  @Test func hiddenFloatingPanePausesTitlesForDetachedInactiveTabsToo() {
    let firstID = ContentID()
    let secondID = ContentID()
    let runtime = ContentRuntime()
    let first = ChromeTabContent(id: firstID)
    let second = ChromeTabContent(id: secondID)
    _ = runtime.provision(first, at: .fallback)
    _ = runtime.provision(second, at: .fallback)
    var layout = singleTabLayout(contentID: firstID.rawValue)
    layout.panes[0].tabs.append(singleTabLayout(contentID: secondID.rawValue).panes[0].tabs[0])
    let paneID = layout.panes[0].id
    let host = makeHost(layout: layout, runtime: runtime)
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 200, height: 200),
      styleMask: .borderless, backing: .buffered, defer: true)
    defer { window.orderOut(nil) }
    host.windowedPaneIDs = { [paneID] }
    host.paneWindow = { _ in window }
    first.terminalChrome.reportedTitle = "First"
    second.terminalChrome.reportedTitle = "Second"
    host.applySurfaceActivity()
    first.terminalChrome.reportedTitle = "Hidden first"
    second.terminalChrome.reportedTitle = "Hidden second"
    second.terminalChrome.progress = .init(style: .indeterminate)
    #expect(first.terminalChrome.presentedTitle == "First")
    #expect(second.terminalChrome.presentedTitle == "Second")
    #expect(second.terminalChrome.presentedProgress == nil)
    // An unknown window fails open during a window-mode transition.
    host.paneWindow = { _ in nil }
    host.applySurfaceActivity()
    #expect(first.terminalChrome.presentedTitle == "Hidden first")
    #expect(second.terminalChrome.presentedTitle == "Hidden second")
    #expect(second.terminalChrome.presentedProgress == .init(style: .indeterminate))
  }

  @Test func aWindowedPaneReclaimsFirstResponderWhileTheWorktreeIsDeselected() {
    let surfaceID = UUID()
    let layout = singleTabLayout(contentID: surfaceID)
    let host = makeHost(layout: layout)
    let paneID = layout.panes[0].id

    host.isSelected = { false }
    host.windowedPaneIDs = { [paneID] }

    // The pane owns its own window's focus, whichever worktree is selected.
    #expect(host.shouldClaimFocus(surfaceID))
  }
}

/// Pins the render-host claim invariants the steal-proof mount depends on.
@MainActor
struct WorktreeContentRuntimeRenderHostTests {
  @Test func aNewerClaimInvalidatesTheOlderOne() {
    let runtime = ContentRuntime()
    let contentID = ContentID()
    let first = runtime.claimRenderHost(for: contentID)
    #expect(runtime.isCurrentRenderHost(first, for: contentID))
    let second = runtime.claimRenderHost(for: contentID)
    #expect(!runtime.isCurrentRenderHost(first, for: contentID))
    #expect(runtime.isCurrentRenderHost(second, for: contentID))
  }

  @Test func aClaimSurvivesRemovalForTheReattachFlow() {
    let runtime = ContentRuntime()
    let content = ChromeTabContent(id: ContentID())
    #expect(runtime.provision(content, at: .fallback))
    let claim = runtime.claimRenderHost(for: content.id)
    // Reattach removes and re-provisions the same ID under the live host.
    runtime.remove(content.id, tombstone: false)
    #expect(runtime.isCurrentRenderHost(claim, for: content.id))
  }

  @Test func confirmKillReleasesTheClaim() {
    let runtime = ContentRuntime()
    let content = ChromeTabContent(id: ContentID())
    #expect(runtime.provision(content, at: .fallback))
    let claim = runtime.claimRenderHost(for: content.id)
    runtime.remove(content.id, tombstone: true)
    runtime.confirmKill(content.id)
    #expect(!runtime.isCurrentRenderHost(claim, for: content.id))
  }
}
