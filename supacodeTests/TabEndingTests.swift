import AppKit
import Clocks
import ComposableArchitecture
import Dependencies
import DependenciesTestSupport
import Foundation
import GhosttyKit
import SupacodeSettingsFeature
import SupacodeSettingsShared
import Testing

@testable import supacode

/// Which ends keep a tab, what it says then, and how it goes on.
@MainActor
struct TabEndingTests {
  private struct Harness {
    let host: WorktreeContentHost
    let view: GhosttySurfaceView
    let content: TerminalContent
    let runtime: ContentRuntime
    let clock = TestClock()
    let actions = LockIsolated<[LayoutFeature.Action]>([])

    init(host remoteHost: RemoteHost? = nil, isLocked: Bool = false, isSplit: Bool = false) throws {
      let view = GhosttySurfaceView(
        id: UUID(), runtime: GhosttyRuntime(), workingDirectory: nil, initialGeometry: .fallback,
        context: GHOSTTY_SURFACE_CONTEXT_TAB)
      self.view = view
      content = TerminalContent(
        id: ContentID(rawValue: view.id),
        makeSurface: { _, _, _ in .init(view: view, usesZmx: true) },
        initialState: TerminalContentState(workingDirectory: nil))
      runtime = ContentRuntime()
      let directory = URL(fileURLWithPath: "/tmp/repo/wt-ending")
      let root = URL(fileURLWithPath: "/tmp/repo")
      let worktree =
        remoteHost.map {
          Worktree(
            id: WorktreeID("devbox:wt"), name: "wt", detail: "", workingDirectory: directory, repositoryRootURL: root,
            host: $0)
        }
        ?? Worktree(
          id: WorktreeID("/tmp/repo/wt-ending"), name: "wt", detail: "", workingDirectory: directory,
          repositoryRootURL: root)
      host = WorktreeContentHost(worktree: worktree, runtime: runtime, clock: clock, runSetupScript: false)
      let paneID = PaneID()
      let tabID = TabID(rawValue: view.id)
      let tab = TabItem(id: tabID, title: "Tab", content: content.snapshot(), isLocked: isLocked)
      var layout = PaneLayout(
        tree: SplitTree(view: paneID), panes: [Pane(id: paneID, tabs: [tab], selectedTabID: tabID)],
        focusedPaneID: paneID)
      if isSplit {
        let other = PaneID()
        layout.tree = try layout.tree.inserting(view: other, at: paneID, direction: .right)
        layout.panes.append(Pane(id: other))
      }
      host.layout = { layout }
      let actions = actions
      host.sendLayoutAction = { action in actions.withValue { $0.append(action) } }
      #expect(runtime.provision(content, at: .fallback))
      LayoutSurfaceConduit(host: host, runtime: runtime, handleUnexpectedZmxClose: { _ in })
        .wire(view, contentID: content.id)
    }

    var tabID: TabID { TabID(rawValue: view.id) }
    var ending: TabEnding? { content.terminalChrome.ending }

    func exit(_ code: UInt32, after milliseconds: UInt64) {
      var action = ghostty_action_s(tag: GHOSTTY_ACTION_SHOW_CHILD_EXITED, action: .init())
      action.action.child_exited = .init(exit_code: code, timetime_ms: milliseconds)
      _ = view.bridge.handleAction(target: ghostty_target_s(), action: action)
    }

    func loseConnection() {
      view.bridge.onContextSignal?(1, SSHReconnectLoop.connectionLostSignal, "event=lost")
    }

    func close() {
      runtime.remove(content.id, tombstone: false)
    }
  }

  @Test func textNamesTheCodeAndTheTime() {
    let start = Date(timeIntervalSince1970: 0)
    func text(_ ending: TabEnding, after seconds: TimeInterval = 0) -> String {
      "\(ending.title) | \(ending.detail(now: start.addingTimeInterval(seconds)))"
    }
    #expect(text(.script(exitCode: 1, duration: .seconds(134))) == "Failed | exit 1, 2m 14s")
    #expect(text(.script(exitCode: 0, duration: .milliseconds(48_900))) == "Finished | 48s")
    #expect(text(.script(exitCode: 0, duration: .seconds(3_780))) == "Finished | 1h 3m")
    #expect(text(.endedRightAway(exitCode: 127)) == "Ended right away | exit 127")
    #expect(text(.endedRightAway(exitCode: 0)) == "Ended right away | ")
    #expect(text(.connectionLost(since: start), after: 30) == "Connection lost | ")
    #expect(text(.connectionLost(since: start), after: 8 * 3_600) == "Connection lost | 8h ago")
  }

  @Test(.dependencies) func anOrdinaryExitDoesNotKeepTheTab() throws {
    let harness = try Harness()
    defer { harness.close() }
    harness.exit(1, after: 5_000)
    #expect(harness.ending == nil)
    #expect(harness.content.isHibernatable)
  }

  @Test(.dependencies) func anEndRightAfterTheStartKeepsTheTabUntilThePersonClosesIt() throws {
    let harness = try Harness()
    defer { harness.close() }
    harness.exit(127, after: 100)
    #expect(harness.ending == .endedRightAway(exitCode: 127))
    #expect(harness.content.terminalChrome.status == .failed)
    #expect(!harness.content.isHibernatable)
    // Its zmx session may live on, so closing asks.
    #expect(harness.content.work == .connectionLost)

    // Ghostty asks at every key.
    harness.view.bridge.onCloseRequest?(false)
    #expect(harness.actions.value.isEmpty)

    harness.host.performBindingAction("close_surface", onSurfaceID: harness.view.id)
    harness.view.bridge.onCloseRequest?(false)
    #expect(harness.actions.value == [.contentRequestedClose(content: harness.content.id, scope: .tab)])
  }

  @Test(.dependencies) func aLostConnectionKeepsTheTabAndTakesNoTyping() throws {
    let harness = try Harness(host: RemoteHost(alias: "devbox"))
    defer { harness.close() }
    let now = Date(timeIntervalSince1970: 100)
    withDependencies {
      $0.date = .constant(now)
    } operation: {
      harness.loseConnection()
    }
    #expect(harness.ending == .connectionLost(since: now))
    #expect(harness.view.bridge.state.readOnly == GHOSTTY_READONLY_ON)
    // The session on the host may live on, so closing asks.
    #expect(harness.content.work == .connectionLost)
    harness.view.bridge.onCloseRequest?(false)
    #expect(harness.actions.value.isEmpty)
  }

  @Test(.dependencies) func aRemoteScriptThatEndedClosesWithoutAQuestion() throws {
    let harness = try Harness(host: RemoteHost(alias: "devbox"), isLocked: true)
    defer { harness.close() }
    let script = ScriptDefinition(kind: .test, name: "Lint", command: "npm run lint")
    harness.host.trackBlockingScript(kind: .script(script), tabID: harness.tabID, launchDirectory: nil)
    let now = Date(timeIntervalSince1970: 100)
    withDependencies {
      $0.date = .constant(now)
    } operation: {
      harness.exit(255, after: 5_000)
    }
    #expect(harness.ending == .connectionLost(since: now))
    #expect(harness.content.work == .none)
  }

  @Test(.dependencies) func anEndedTerminalForgetsItsAgents() throws {
    let harness = try Harness()
    defer { harness.close() }
    let closed = LockIsolated<[Set<UUID>]>([])
    harness.host.onSurfacesClosed = { ids in closed.withValue { $0.append(ids) } }
    harness.content.terminalChrome.agent = AgentStatus(
      agent: .claude, surfaceID: harness.view.id, state: ActivityState(.waiting))
    #expect(harness.content.terminalChrome.status == .waiting)
    harness.exit(127, after: 100)
    #expect(harness.content.terminalChrome.status == .failed)
    #expect(closed.value == [[harness.view.id]])
  }

  @Test(.dependencies) func aLostConnectionShowsBeforeWhatTheAgentSaidLast() throws {
    let harness = try Harness(host: RemoteHost(alias: "devbox"))
    defer { harness.close() }
    let closed = LockIsolated<[Set<UUID>]>([])
    harness.host.onSurfacesClosed = { ids in closed.withValue { $0.append(ids) } }
    harness.content.terminalChrome.agent = AgentStatus(
      agent: .claude, surfaceID: harness.view.id, state: ActivityState(.waiting))
    withDependencies {
      $0.date = .constant(Date(timeIntervalSince1970: 100))
    } operation: {
      harness.loseConnection()
    }
    #expect(harness.content.terminalChrome.status == .failed)
    // It may still work on the host.
    #expect(closed.value.isEmpty)
  }

  @Test(.dependencies) func aLocalProgramCannotClaimALostConnection() throws {
    let harness = try Harness()
    defer { harness.close() }
    harness.loseConnection()
    #expect(harness.ending == nil)
  }

  @Test(.dependencies) func aScriptShowsThatItWorksThenHowItEnded() async throws {
    let harness = try Harness(isLocked: true)
    defer { harness.close() }
    let script = ScriptDefinition(kind: .test, name: "Lint", command: "npm run lint")
    harness.host.trackBlockingScript(kind: .script(script), tabID: harness.tabID, launchDirectory: nil)
    harness.host.blockingScriptDidLaunch(in: harness.tabID)
    #expect(harness.content.terminalChrome.status == .working)

    await harness.clock.advance(by: .seconds(134))
    harness.host.handleBlockingScriptCommandFinished(tabID: harness.tabID, exitCode: 1)
    #expect(harness.ending == .script(exitCode: 1, duration: .seconds(134)))
    #expect(harness.ending?.tabNote == "exit 1")
    #expect(harness.content.terminalChrome.status == .failed)
    #expect(harness.host.finishedScript(in: harness.tabID)?.id == script.id)
  }

  @Test(.dependencies) func aStoppedScriptIsNoFailure() throws {
    let harness = try Harness(isLocked: true)
    defer { harness.close() }
    let script = ScriptDefinition(kind: .run, name: "Run", command: "npm start")
    harness.host.trackBlockingScript(kind: .script(script), tabID: harness.tabID, launchDirectory: nil)
    harness.host.blockingScriptDidLaunch(in: harness.tabID)
    harness.host.handleBlockingScriptCommandFinished(
      tabID: harness.tabID, exitCode: BlockingScriptRunner.interruptedExitCode)
    #expect(harness.ending == nil)
    #expect(harness.content.terminalChrome.status == .idle)
  }

  @Test(.dependencies) func theMenuKnowsWhereItsTerminalIs() throws {
    let alone = try Harness(isLocked: true)
    defer { alone.close() }
    var menu = alone.view.makeContextMenu(hasSelection: false)
    #expect(menu.item(withTitle: "Copy") == nil)
    #expect(menu.item(withTitle: "Zoom Pane")?.isEnabled == false)
    #expect(menu.item(withTitle: "Rename Tab…")?.isEnabled == false)
    #expect(menu.item(withTitle: "Split Right")?.keyEquivalent == "d")
    #expect(menu.item(withTitle: "Split Down")?.keyEquivalentModifierMask == [.command, .shift])

    let split = try Harness(isSplit: true)
    defer { split.close() }
    menu = split.view.makeContextMenu(hasSelection: true)
    #expect(menu.item(withTitle: "Copy") != nil)
    menu.performActionForItem(at: menu.indexOfItem(withTitle: "Zoom Pane"))
    #expect(split.actions.value == [.contentRequestedToggleZoom(content: split.content.id)])
  }

  @Test func anEmptyWorktreeOffersOnlyScriptsThatCanRun() {
    let run = ScriptDefinition(kind: .run, name: "Run", command: "npm start")
    let blank = ScriptDefinition(kind: .test, name: "Test", command: " \n")
    #expect(EmptyTerminalPaneView.runnable([run, blank], isLoaded: true) == [run])
    #expect(EmptyTerminalPaneView.runnable([run], isLoaded: false).isEmpty)
  }

  // MARK: - Going on in the same place.

  private struct ManagerHarness {
    let manager: WorktreeTerminalManager
    let store: StoreOf<AppFeature>
    let requests: AsyncStream<ContentRequest>
    let worktree = Worktree(
      id: WorktreeID("/tmp/repo/wt-again"), name: "wt", detail: "",
      workingDirectory: URL(fileURLWithPath: "/tmp/repo/wt-again"),
      repositoryRootURL: URL(fileURLWithPath: "/tmp/repo"))

    @MainActor init(zmxClient: ZmxClient = .noop) {
      manager = withDependencies {
        $0.zmxClient = zmxClient
      } operation: {
        WorktreeTerminalManager(runtime: GhosttyRuntime())
      }
      let (requests, continuation) = AsyncStream.makeStream(of: ContentRequest.self)
      self.requests = requests
      store = Store(initialState: AppFeature.State()) {
        AppFeature()
      } withDependencies: {
        $0.uuid = .incrementing
        $0.continuousClock = ImmediateClock()
        // The manager works on the live registry.
        $0.contentRuntime = .liveValue
        $0[LayoutContentFactory.self] = LayoutContentFactory { request in
          continuation.yield(request)
          return ChromeTabContent(id: request.contentID, workingDirectory: "/tmp/repo/wt-again/src")
        }
        $0[ContentSessionKiller.self] = ContentSessionKiller(kill: { _, _ in })
      }
      manager.appStore = store
    }

    @MainActor var layout: PaneLayout? {
      store.withState { $0.terminals.layouts[id: worktree.id]?.layout }
    }

    @MainActor func removeContents() {
      for id in layout?.allContentIDs ?? [] { ContentRuntime.liveValue.remove(id, tombstone: false) }
    }
  }

  /// zmx attaches to a session that runs on, and starts a new shell when there is none.
  @Test(
    .dependencies, .timeLimit(.minutes(15)),
    arguments: [(TabEnding.connectionLost(since: .distantPast), true), (.endedRightAway(exitCode: 1), false)])
  func restartStartsTheSameTabAgainInItsFolder(_ ending: TabEnding, killsSession: Bool) async throws {
    let killed = LockIsolated<[String]>([])
    var zmxClient = ZmxClient.noop
    zmxClient.isBundled = { true }
    zmxClient.killSession = { id in killed.withValue { $0.append(id) } }
    let harness = ManagerHarness(zmxClient: zmxClient)
    let id = UUID()
    harness.manager.handleCommand(.createTab(harness.worktree, runSetupScriptIfNew: false, id: id))
    defer { harness.removeContents() }
    var requests = harness.requests.makeAsyncIterator()
    // The tab opens a turn later.
    _ = await requests.next()
    let contentID = ContentID(rawValue: id)
    let chrome = ContentRuntime.liveValue.content(for: contentID)?.chrome as? TerminalTabChrome
    try #require(chrome).ending = ending

    harness.manager.restartEndedTab(TabID(rawValue: id), worktreeID: harness.worktree.id)

    var restarted: ContentRequest?
    while restarted == nil, let request = await requests.next() {
      if request.origin == .restored { restarted = request }
    }
    #expect(restarted?.tabID == TabID(rawValue: id))
    #expect(restarted?.contentID == contentID)
    #expect(killed.value == (killsSession ? [ZmxSessionID.make(surfaceID: id)] : []))
    #expect(
      restarted?.content == .terminal(TerminalContentState(workingDirectory: "/tmp/repo/wt-again/src")))
  }

  @Test(.dependencies) func runningAgainReplacesTheTabInItsPane() throws {
    let harness = ManagerHarness()
    let script = ScriptDefinition(kind: .test, name: "Lint", command: "true")
    harness.manager.handleCommand(.runBlockingScript(harness.worktree, kind: .script(script), script: "true"))
    defer { harness.removeContents() }
    let pane = try #require(harness.layout?.panes.first)
    let first = try #require(pane.tabs.first?.id)
    let host = try #require(harness.manager.hostIfExists(for: harness.worktree.id))
    // Still running: nothing to run again.
    harness.manager.runScriptAgain(in: first, worktreeID: harness.worktree.id)
    #expect(harness.layout?.panes[id: pane.id]?.tabs.map(\.id) == [first])

    host.handleBlockingScriptCommandFinished(tabID: first, exitCode: 1)
    // Deleted meanwhile: the old command does not run.
    harness.manager.runScriptAgain(in: first, worktreeID: harness.worktree.id)
    #expect(harness.layout?.panes[id: pane.id]?.tabs.map(\.id) == [first])
    #expect(harness.store.withState { $0.repositories.messages.map(\.title) } == ["Script not found"])

    var edited = script
    edited.command = "false"
    @Shared(.settingsFile) var settingsFile: SettingsFile
    $settingsFile.withLock { $0.global.globalScripts = [edited] }
    #expect(host.scriptToRunAgain(in: first)?.command == "false")
    harness.manager.runScriptAgain(in: first, worktreeID: harness.worktree.id)

    let tabs = try #require(harness.layout?.panes[id: pane.id]?.tabs)
    #expect(tabs.count == 1)
    #expect(tabs.first?.id != first)
    #expect(host.isBlockingScriptRunning(kind: .script(script)))
  }
}
