import ComposableArchitecture
import Dependencies
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import Sharing
import SupacodeSettingsFeature
import SupacodeSettingsShared
import Testing

@testable import supacode

/// Pins the manager's creation-ack contract: every `createTab` command emits
/// either the success pair (`tabCreated` + `surfaceCreated`) or a
/// `surfaceCreationFailed`, so a CLI or deeplink client can never strand on
/// the watchdog.
@MainActor
struct WorktreeTerminalManagerAckTests {
  private struct Harness {
    let manager: WorktreeTerminalManager
    let store: Store<AppFeature.State, AppFeature.Action>
    let worktree: Worktree
  }

  private func makeWorktree(id: String = "/tmp/repo/wt-ack") -> Worktree {
    Worktree(
      id: WorktreeID(id),
      name: URL(fileURLWithPath: id).lastPathComponent,
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: id),
      repositoryRootURL: URL(fileURLWithPath: "/tmp/repo")
    )
  }

  /// Manager wired to a live store whose factory provisions inert content, so
  /// creation flows run end to end without spawning surfaces.
  private func makeHarness(
    storage: SettingsFileStorage = .inMemory(),
    defaults: UserDefaults = .inMemory,
    clock: any Clock<Duration> = ContinuousClock(),
    killRemoteSession: @escaping @Sendable (RemoteHost, String) -> Void = { _, _ in }
  ) -> Harness {
    let worktree = makeWorktree()
    let manager = withDependencies {
      $0.settingsFileStorage = storage
      $0.defaultAppStorage = defaults
      $0.zmxClient = ZmxClient(
        executableURL: { nil },
        isBundled: { false },
        killSession: { _ in },
        killRemoteSession: { host, session in killRemoteSession(host, session) },
        listSessionsWithClients: { nil }
      )
    } operation: {
      WorktreeTerminalManager(runtime: GhosttyRuntime(), clock: clock)
    }
    let store = Store(
      initialState: AppFeature.State(
        repositories: RepositoriesFeature.State(),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      // One shared registry: the per-access `testValue` would otherwise hand
      // provision and lookup different runtimes.
      $0.contentRuntime = ContentRuntime()
      $0[LayoutContentFactory.self] = LayoutContentFactory { request in
        InertTabContent(id: request.contentID, state: request.content)
      }
      $0[ContentSessionKiller.self] = ContentSessionKiller(kill: { _, _ in })
    }
    manager.appStore = store
    return Harness(manager: manager, store: store, worktree: worktree)
  }

  /// One long-lived subscription per test: resubscribing between commands
  /// would strand one-shot events in the abandoned stream. Pulls creation
  /// events only; state replays (indicator counts, projections) pass through.
  private final class CreationEvents {
    // Tests pull sequentially on one task; the iterator only needs to escape
    // the actor so its mutating async `next` can run across suspensions.
    nonisolated(unsafe) private var iterator: AsyncStream<TerminalClient.Event>.AsyncIterator

    init(_ manager: WorktreeTerminalManager) {
      iterator = manager.eventStream().makeAsyncIterator()
    }

    func next(_ count: Int) async -> [TerminalClient.Event] {
      var events: [TerminalClient.Event] = []
      while events.count < count, let event = await iterator.next() {
        switch event {
        case .tabCreated, .surfaceCreated, .surfaceCreationFailed, .initialTabCreationFailed:
          events.append(event)
        default:
          continue
        }
      }
      return events
    }
  }

  @Test(.dependencies) func explicitIDCreateEmitsTheSuccessPair() async {
    let harness = makeHarness()
    let pump = CreationEvents(harness.manager)
    let id = UUID()
    harness.manager.handleCommand(
      .createTab(harness.worktree, runSetupScriptIfNew: false, id: id, focusing: false))

    let events = await pump.next(2)
    #expect(events.contains(.tabCreated(worktreeID: harness.worktree.id)))
    #expect(events.contains(.surfaceCreated(worktreeID: harness.worktree.id, id: id)))
    // The documented invariant: the initial surface ID equals the tab ID.
    let layout = harness.store.withState { $0.terminals.layouts[id: harness.worktree.id]?.layout }
    #expect(layout?.pane(containingTab: TabID(rawValue: id))?.tabs[id: TabID(rawValue: id)]?.content.id.rawValue == id)
  }

  @Test(.dependencies) func createWithoutAStoreDrainsTheAckAsFailure() async {
    let worktree = makeWorktree()
    let manager = withDependencies {
      $0.zmxClient = .noop
    } operation: {
      WorktreeTerminalManager(runtime: GhosttyRuntime())
    }
    let pump = CreationEvents(manager)
    let id = UUID()
    manager.handleCommand(.createTab(worktree, runSetupScriptIfNew: false, id: id, focusing: false))

    let events = await pump.next(1)
    guard case .surfaceCreationFailed(let worktreeID, let attemptedID, _) = events.first else {
      Issue.record("Expected surfaceCreationFailed, got \(events)")
      return
    }
    #expect(worktreeID == worktree.id)
    #expect(attemptedID == id)
  }

  @Test(.dependencies) func ensureInitialTabWithoutAStoreEmitsInitialTabFailure() async {
    // The initial bootstrap emits its own failure event so only it settles the
    // worktree-new ack and the creation-progress overlay.
    let worktree = makeWorktree()
    let manager = withDependencies {
      $0.zmxClient = .noop
    } operation: {
      WorktreeTerminalManager(runtime: GhosttyRuntime())
    }
    let pump = CreationEvents(manager)
    manager.handleCommand(.ensureInitialTab(worktree, runSetupScriptIfNew: false, focusing: false))

    let events = await pump.next(1)
    guard case .initialTabCreationFailed(let worktreeID, _) = events.first else {
      Issue.record("Expected initialTabCreationFailed, got \(events)")
      return
    }
    #expect(worktreeID == worktree.id)
  }

  @Test(.dependencies) func collidingContentIDCreateFailsInsteadOfFalselyAcking() async {
    let harness = makeHarness()
    let pump = CreationEvents(harness.manager)
    let first = UUID()
    harness.manager.handleCommand(
      .createTab(harness.worktree, runSetupScriptIfNew: false, id: first, focusing: false))
    _ = await pump.next(2)

    // Reusing the surface id of the EXISTING tab must refuse and say so, not
    // match the old content and ack a creation that never happened.
    harness.manager.handleCommand(
      .createTab(harness.worktree, runSetupScriptIfNew: false, id: first, focusing: false))
    let events = await pump.next(1)
    guard case .surfaceCreationFailed = events.first else {
      Issue.record("Expected surfaceCreationFailed, got \(events)")
      return
    }
  }

  @Test(.dependencies) func ensureInitialTabOnAPopulatedLayoutStillAcks() async {
    let harness = makeHarness()
    let pump = CreationEvents(harness.manager)
    harness.manager.handleCommand(
      .createTab(harness.worktree, runSetupScriptIfNew: false, id: UUID(), focusing: false))
    _ = await pump.next(2)

    // A hydrated or already-bootstrapped layout resolves a waiting
    // worktree-new ack instead of stranding it until the watchdog.
    harness.manager.handleCommand(
      .ensureInitialTab(harness.worktree, runSetupScriptIfNew: false, focusing: false))
    let events = await pump.next(1)
    #expect(events.first == .tabCreated(worktreeID: harness.worktree.id))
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
              title: "Restored",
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

  @Test(.dependencies) func removingADeletedWorktreesLayoutWorksWithoutAHost() async throws {
    // Layouts persist to UserDefaults now; signal each write so the async
    // incremental flush can be awaited without polling.
    let (fileWrites, writeSignal) = AsyncStream<LayoutsFile>.makeStream()
    let defaults = LayoutsSignalingDefaults { data in
      if let file = try? JSONDecoder().decode(LayoutsFile.self, from: data) {
        writeSignal.yield(file)
      }
    }
    let harness = makeHarness(defaults: defaults)
    let contentID = UUID()
    let layout = singleTabLayout(contentID: contentID)
    let record = LayoutRecord(layout: layout)
    defaults.seed(
      try JSONEncoder().encode(LayoutsFile(worktrees: [harness.worktree.id.rawValue: record]))
    )
    // Hydrated but never selected: no host exists for this worktree.
    harness.store.send(
      .terminals(
        .layoutsHydrated(LayoutsFile(worktrees: [harness.worktree.id.rawValue: record]))
      )
    )
    #expect(harness.store.withState { $0.terminals.layouts[id: harness.worktree.id] } != nil)

    harness.manager.handleCommand(
      .removeWorktreeLayout(worktreeID: harness.worktree.id, remoteHost: nil))

    // The in-memory layout detaches AND the persisted record goes with it;
    // this hostless-hydrated case is exactly the one roster prune cannot reach.
    #expect(harness.store.withState { $0.terminals.layouts[id: harness.worktree.id] } == nil)
    var writes = fileWrites.makeAsyncIterator()
    let written = await writes.next()
    #expect(written?.worktrees.isEmpty == true)
  }

  @Test(.dependencies) func quitBeforeTheDebounceStillDeletesAClearedUnopenedLayout() throws {
    let defaults = UserDefaults.inMemory
    let harness = makeHarness(defaults: defaults)
    let cleared = WorktreeID("/tmp/repo/wt-cleared")
    let kept = WorktreeID("/tmp/repo/wt-kept")
    let file = LayoutsFile(
      worktrees: [
        harness.worktree.id.rawValue: LayoutRecord(layout: singleTabLayout(contentID: UUID())),
        cleared.rawValue: LayoutRecord(layout: singleTabLayout(contentID: UUID())),
        kept.rawValue: LayoutRecord(layout: singleTabLayout(contentID: UUID())),
      ]
    )
    defaults.set(try JSONEncoder().encode(file), forKey: LayoutsFile.userDefaultsKey)
    harness.store.send(.terminals(.layoutsHydrated(file)))
    // Only this worktree was visited since launch.
    _ = harness.manager.host(for: harness.worktree)

    // What Terminate All sends, with the quit landing before the debounce.
    for worktreeID in [harness.worktree.id, cleared] {
      let paneID = try #require(harness.manager.layoutState(for: worktreeID)?.layout.panes.first?.id)
      harness.manager.sendLayout(worktreeID, .closePane(id: paneID))
      harness.manager.markLayoutDirty(worktreeID: worktreeID)
    }
    harness.manager.cancelPendingLayoutSaves()
    harness.manager.saveAllLayoutSnapshots()

    guard case .file(let saved) = LayoutsFile.readPersisted(from: defaults) else {
      Issue.record("Expected a readable layouts value.")
      return
    }
    // An unopened worktree that still has its tabs is left alone.
    #expect(Set(saved.worktrees.keys) == [kept.rawValue])
  }

  private struct SavingHarness {
    let harness: Harness
    let clock: TestClock<Duration>
    let writes: LockIsolated<[LayoutsFile]>
    /// Signal to let a blocked first write finish.
    let gate: DispatchSemaphore
    let saved: AsyncStream<Void>
    let other: Worktree
    let surfaceID: UUID
    let otherSurfaceID: UUID
  }

  /// Two opened worktrees with stored layouts, both running a busy agent.
  private func makeSavingHarness(blockingFirstWrite: Bool = false) throws -> SavingHarness {
    let (saved, signal) = AsyncStream<Void>.makeStream()
    let writes = LockIsolated<[LayoutsFile]>([])
    let gate = DispatchSemaphore(value: 0)
    let defaults = LayoutsSignalingDefaults { data in
      // Only the quit save, which the blocking tests reach, may run on main.
      #expect(blockingFirstWrite || !Thread.isMainThread)
      guard let file = try? JSONDecoder().decode(LayoutsFile.self, from: data) else { return }
      writes.withValue { $0.append(file) }
      signal.yield()
      if blockingFirstWrite, writes.value.count == 1 { gate.wait() }
    }
    let clock = TestClock()
    let harness = makeHarness(defaults: defaults, clock: clock)
    let other = makeWorktree(id: "/tmp/repo/wt-other")
    let surfaceID = UUID()
    let otherSurfaceID = UUID()
    let file = LayoutsFile(
      worktrees: [
        harness.worktree.id.rawValue: LayoutRecord(layout: singleTabLayout(contentID: surfaceID)),
        other.id.rawValue: LayoutRecord(layout: singleTabLayout(contentID: otherSurfaceID)),
      ]
    )
    defaults.seed(try JSONEncoder().encode(file))
    harness.store.send(.terminals(.layoutsHydrated(file)))
    _ = harness.manager.host(for: harness.worktree)
    _ = harness.manager.host(for: other)
    let busy = TerminalLayoutSnapshot.SurfaceAgentRecord(agent: "claude", pids: [42], activity: "busy")
    harness.manager.currentAgentsBySurface = { [surfaceID: [busy], otherSurfaceID: [busy]] }
    return SavingHarness(
      harness: harness, clock: clock, writes: writes, gate: gate, saved: saved,
      other: other, surfaceID: surfaceID, otherSurfaceID: otherSurfaceID)
  }

  private func agentSurfaces(in file: LayoutsFile?) -> Set<UUID> {
    let layouts = file.map { Array($0.worktrees.values) } ?? []
    return Set(layouts.flatMap { $0.layout.allAgentRecords() }.map { $0.surfaceID })
  }

  @Test(.dependencies, .timeLimit(.minutes(15)))
  func constantAgentActivitySavesOnlyItsOwnWorktreeWithinASecond() async throws {
    let saving = try makeSavingHarness()
    // A change every 400 ms never leaves a quiet second.
    for _ in 0..<3 {
      saving.harness.manager.markLayoutsDirty(surfaceIDs: [saving.surfaceID])
      await saving.clock.advance(by: .milliseconds(400))
    }

    for await _ in saving.saved { break }
    #expect(saving.writes.value.count == 1)
    #expect(agentSurfaces(in: saving.writes.value.last) == [saving.surfaceID])
  }

  @Test(.dependencies, .timeLimit(.minutes(15)))
  func aTitleIsSavedWithTheNextDirectoryChangeInsteadOfOnItsOwn() async throws {
    let saving = try makeSavingHarness()
    let contentID = ContentID(rawValue: saving.surfaceID)
    #expect(ContentRuntime.liveValue.provision(ChromeTabContent(id: contentID), at: .fallback))
    defer { ContentRuntime.liveValue.remove(contentID, tombstone: false) }
    let host = saving.harness.manager.host(for: saving.harness.worktree)

    for frame in 0..<5 {
      host.updateReportedTitle(for: contentID, title: "Working \(frame)")
      await saving.clock.advance(by: .seconds(1))
    }
    host.onWorkingDirectoryChanged?()
    await saving.clock.advance(by: .seconds(1))

    for await _ in saving.saved { break }
    #expect(saving.writes.value.count == 1)
    let layout = saving.writes.value.last?.worktrees[saving.harness.worktree.id.rawValue]?.layout
    #expect(layout?.panes.first?.tabs.first?.title == "Working 4")
  }

  @Test(.dependencies, .timeLimit(.minutes(15)))
  func anAnimatedTitleAloneIsSavedOnceInTenSeconds() async throws {
    let saving = try makeSavingHarness()
    let contentID = ContentID(rawValue: saving.surfaceID)
    #expect(ContentRuntime.liveValue.provision(ChromeTabContent(id: contentID), at: .fallback))
    defer { ContentRuntime.liveValue.remove(contentID, tombstone: false) }
    let host = saving.harness.manager.host(for: saving.harness.worktree)

    for frame in 0..<10 {
      host.updateReportedTitle(for: contentID, title: "Working \(frame)")
      await saving.clock.advance(by: .seconds(1))
    }

    for await _ in saving.saved { break }
    #expect(saving.writes.value.count == 1)
    let layout = saving.writes.value.last?.worktrees[saving.harness.worktree.id.rawValue]?.layout
    #expect(layout?.panes.first?.tabs.first?.title == "Working 9")
  }

  @Test(.dependencies, .timeLimit(.minutes(15)))
  func quitKeepsARemovalMadeDuringAWrite() async throws {
    let saving = try makeSavingHarness(blockingFirstWrite: true)
    let manager = saving.harness.manager
    manager.markLayoutsDirty()
    await saving.clock.advance(by: .seconds(1))
    var saved = saving.saved.makeAsyncIterator()
    _ = await saved.next()

    manager.handleCommand(.removeWorktreeLayout(worktreeID: saving.harness.worktree.id, remoteHost: nil))
    // What `applicationWillTerminate` does; nothing else gets to run in between.
    manager.cancelPendingLayoutSaves()
    saving.gate.signal()
    manager.saveAllLayoutSnapshots()

    #expect(saving.writes.value.last?.worktrees.keys.sorted() == [saving.other.id.rawValue])
  }

  @Test(.dependencies, .timeLimit(.minutes(15)))
  func aWorktreeRecreatedDuringAWriteKeepsItsNewLayout() async throws {
    let saving = try makeSavingHarness(blockingFirstWrite: true)
    let manager = saving.harness.manager
    let worktree = saving.harness.worktree
    manager.markLayoutsDirty()
    await saving.clock.advance(by: .seconds(1))
    var saved = saving.saved.makeAsyncIterator()
    _ = await saved.next()

    manager.handleCommand(.removeWorktreeLayout(worktreeID: worktree.id, remoteHost: nil))
    let recreated = LayoutRecord(layout: singleTabLayout(contentID: UUID()))
    saving.harness.store.send(
      .terminals(.layoutsHydrated(LayoutsFile(worktrees: [worktree.id.rawValue: recreated]))))
    _ = manager.host(for: worktree)
    manager.markLayoutDirty(worktreeID: worktree.id)
    await saving.clock.advance(by: .seconds(1))
    saving.gate.signal()

    // The removal and the new layout.
    _ = await saved.next()
    _ = await saved.next()
    let layout = saving.writes.value.last?.worktrees[worktree.id.rawValue]?.layout
    #expect(layout?.allContentIDs == recreated.layout.allContentIDs)
  }

  @Test(.dependencies, .timeLimit(.minutes(15)))
  func markingEveryOpenedWorktreeCostsOneWrite() async throws {
    let saving = try makeSavingHarness()
    saving.harness.manager.markLayoutsDirty()
    await saving.clock.advance(by: .seconds(1))

    for await _ in saving.saved { break }
    #expect(saving.writes.value.count == 1)
    #expect(agentSurfaces(in: saving.writes.value.last) == [saving.surfaceID, saving.otherSurfaceID])
  }

  @Test(.dependencies, .timeLimit(.minutes(15)), arguments: [false, true])
  func aWorktreeRemovedAroundAPendingSaveStaysRemoved(afterTheTimer: Bool) async throws {
    let saving = try makeSavingHarness()
    let remove = TerminalClient.Command.removeWorktreeLayout(
      worktreeID: saving.harness.worktree.id, remoteHost: nil)
    saving.harness.manager.markLayoutsDirty()
    if !afterTheTimer { saving.harness.manager.handleCommand(remove) }
    await saving.clock.advance(by: .seconds(1))
    if afterTheTimer { saving.harness.manager.handleCommand(remove) }

    // The removal and the other worktree's save, in either order.
    var remaining = 2
    for await _ in saving.saved {
      remaining -= 1
      if remaining == 0 { break }
    }
    #expect(saving.writes.value.last?.worktrees.keys.sorted() == [saving.other.id.rawValue])
    #expect(agentSurfaces(in: saving.writes.value.last) == [saving.otherSurfaceID])
  }

  @Test(.dependencies) func savedTabsOfAnUnopenedWorktreeCountAsTerminalSurfaces() async throws {
    let harness = makeHarness()
    let record = LayoutRecord(layout: singleTabLayout(contentID: UUID()))
    harness.store.send(
      .terminals(.layoutsHydrated(LayoutsFile(worktrees: [harness.worktree.id.rawValue: record]))))
    var iterator = harness.manager.eventStream().makeAsyncIterator()

    let paneID = try #require(record.layout.panes.first?.id)
    harness.manager.sendLayout(harness.worktree.id, .closePane(id: paneID))
    harness.manager.handleLayoutChanged(for: harness.worktree.id, scope: .structural)
    // Ends the collection below; it flips nothing, since the tabs are gone.
    harness.manager.handleCommand(
      .removeWorktreeLayout(worktreeID: harness.worktree.id, remoteHost: nil))

    var flips: [Bool] = []
    while let event = await iterator.next() {
      if case .terminalHasAnySurfaceChanged(let hasAny) = event { flips.append(hasAny) }
      if case .worktreeStateTornDown = event { break }
    }
    #expect(flips == [true, false])
  }

  @Test(.dependencies) func readingSeveralMessagesSendsTheRowOnce() async throws {
    let harness = makeHarness()
    let surfaceID = UUID()
    let host = harness.manager.host(for: harness.worktree)
    host.registerSurfaceState(for: surfaceID)
    func append(_ title: String) {
      withDependencies {
        $0.date = .constant(Date(timeIntervalSince1970: 0))
      } operation: {
        host.appendNotification(title: title, body: "", surfaceID: surfaceID)
      }
    }
    for title in ["1", "2", "3"] { append(title) }
    let seen = Set(host.notifications.map(\.id))
    // Said after the click.
    append("late")
    var iterator = harness.manager.eventStream().makeAsyncIterator()

    harness.manager.markNotificationsRead(worktreeID: harness.worktree.id, notificationIDs: seen)
    // Ends the collection below.
    harness.manager.handleCommand(.removeWorktreeLayout(worktreeID: harness.worktree.id, remoteHost: nil))

    var unread: [[String]] = []
    while let event = await iterator.next() {
      if case .worktreeProjectionChanged(_, let row) = event {
        unread.append(row.notifications.filter { !$0.isRead }.map(\.title))
      }
      if case .worktreeStateTornDown = event { break }
    }
    // The first is what a new listener gets.
    #expect(unread == [["late", "3", "2", "1"], ["late"]])
    #expect(host.surfaceStates[surfaceID]?.unseenNotificationCount == 1)
  }

  @Test(.dependencies) func removingAWorktreeLayoutRetractsItsSurfacesFromPresence() async {
    let harness = makeHarness()
    let contentID = UUID()
    let record = LayoutRecord(layout: singleTabLayout(contentID: contentID))
    // Subscribe before the command so the one-shot event isn't stranded.
    var iterator = harness.manager.eventStream().makeAsyncIterator()
    harness.store.send(
      .terminals(.layoutsHydrated(LayoutsFile(worktrees: [harness.worktree.id.rawValue: record]))))

    harness.manager.handleCommand(
      .removeWorktreeLayout(worktreeID: harness.worktree.id, remoteHost: nil))

    // The prune must retract the surface so AppFeature clears its agent presence.
    var closed: (worktreeID: Worktree.ID, ids: Set<UUID>)?
    while closed == nil, let event = await iterator.next() {
      if case .surfacesClosed(let worktreeID, let ids) = event {
        closed = (worktreeID, ids)
      }
    }
    #expect(closed?.worktreeID == harness.worktree.id)
    #expect(closed?.ids == [contentID])
  }

  @Test(.dependencies) func removingADeletedRemoteWorktreesLayoutKillsItsHostSessions() async {
    let (remoteKills, killSignal) = AsyncStream<(String, String)>.makeStream()
    let harness = makeHarness(killRemoteSession: { host, session in
      killSignal.yield((host.alias, session))
    })
    let contentID = UUID()
    harness.store.send(
      .terminals(
        .layoutsHydrated(
          LayoutsFile(
            worktrees: [
              harness.worktree.id.rawValue: LayoutRecord(layout: singleTabLayout(contentID: contentID))
            ]
          )
        )
      )
    )

    harness.manager.handleCommand(
      .removeWorktreeLayout(
        worktreeID: harness.worktree.id, remoteHost: RemoteHost(alias: "build-box")))

    var kills = remoteKills.makeAsyncIterator()
    let kill = await kills.next()
    #expect(kill?.0 == "build-box")
    #expect(kill?.1 == ZmxSessionID.make(surfaceID: contentID))
  }

  @Test(.dependencies) func aClosedTabEndsItsHostSessionAlsoWhereTheRepositoryIsNotLoaded() async {
    let killed = LockIsolated<[String]>([])
    let harness = makeHarness(killRemoteSession: { host, session in killed.withValue { $0 += [host.alias, session] } })
    let contentID = UUID()
    let worktreeID = RepositoriesFeature.remoteWorktreeID(
      host: RemoteHost(alias: "build-box"), worktreePath: "/srv/app")

    await harness.manager.killSession(for: ContentID(rawValue: contentID), worktreeID: worktreeID)
    #expect(killed.value == ["build-box", ZmxSessionID.make(surfaceID: contentID)])
  }

  @Test(.dependencies) func stoppingAllOnQuitEndsTabsNotOpenedSinceLaunchToo() async {
    let killed = LockIsolated<[String]>([])
    let harness = makeHarness(killRemoteSession: { host, session in killed.withValue { $0 += [host.alias, session] } })
    let contentID = UUID()
    let record = LayoutRecord(layout: singleTabLayout(contentID: contentID))
    harness.store.send(.terminals(.layoutsHydrated(LayoutsFile(worktrees: ["build-box/srv/app": record]))))

    await harness.manager.terminateAllSessions(killBudget: HangGuard.duration)
    #expect(killed.value == ["build-box", ZmxSessionID.make(surfaceID: contentID)])
  }

  @Test(.dependencies) func forgettingARemoteRepositoryEndsNothingOnItsHost() async {
    let (remoteKills, killSignal) = AsyncStream<String>.makeStream()
    let harness = makeHarness(killRemoteSession: { _, session in killSignal.yield(session) })
    let away = RemoteHost(alias: "gpu-lab")
    let restored = RepositoriesFeature.remoteMainWorktree(host: away, remotePath: "/srv/tile-server")
    let deleted = UUID()
    harness.store.send(
      .terminals(
        .layoutsHydrated(
          LayoutsFile(
            worktrees: [
              restored.id.rawValue: LayoutRecord(layout: singleTabLayout(contentID: UUID())),
              harness.worktree.id.rawValue: LayoutRecord(layout: singleTabLayout(contentID: deleted)),
            ]
          )
        )
      )
    )
    _ = harness.manager.host(for: restored)

    harness.manager.handleCommand(
      .forgetRemoteRepository(
        RepositoriesFeature.remoteRepositoryID(host: away, remotePath: "/srv/tile-server"), worktreeIDs: []))
    harness.manager.handleCommand(.prune(keeping: [harness.worktree.id], protectingRepositoryIDs: []))
    // The first session that ends on a host is the one of the worktree deleted after it.
    harness.manager.handleCommand(.removeWorktreeLayout(worktreeID: harness.worktree.id, remoteHost: away))

    var kills = remoteKills.makeAsyncIterator()
    #expect(await kills.next() == ZmxSessionID.make(surfaceID: deleted))
    #expect(harness.manager.hostIfExists(for: restored.id) == nil)
    #expect(harness.store.withState { $0.terminals.layouts[id: restored.id] } == nil)
  }

  @Test(.dependencies) func anchoredCreateLandsInTheAnchorsPane() async {
    let harness = makeHarness()
    let pump = CreationEvents(harness.manager)
    let anchor = UUID()
    harness.manager.handleCommand(
      .createTab(harness.worktree, runSetupScriptIfNew: false, id: anchor, focusing: false))
    _ = await pump.next(2)

    let added = UUID()
    harness.manager.handleCommand(
      .createTab(
        harness.worktree, runSetupScriptIfNew: false, id: added, focusing: false, anchor: anchor))
    _ = await pump.next(2)

    let layout = harness.store.withState { $0.terminals.layouts[id: harness.worktree.id]?.layout }
    let anchorPane = layout?.tab(containingContent: ContentID(rawValue: anchor))?.pane
    #expect(anchorPane?.tabs[id: TabID(rawValue: added)] != nil)
  }
}

/// In-memory `UserDefaults` that signals every layouts blob write, so a test can
/// await the incremental writer's async flush without polling. `seed(_:)` primes
/// the store without signaling.
private nonisolated final class LayoutsSignalingDefaults: UserDefaults, @unchecked Sendable {
  private let lock = NSLock()
  private var store: [String: Data] = [:]
  private let onWrite: @Sendable (Data) -> Void

  init(onWrite: @escaping @Sendable (Data) -> Void) {
    self.onWrite = onWrite
    super.init(suiteName: "layouts-signal-\(UUID().uuidString)")!
  }

  func seed(_ data: Data) {
    lock.lock()
    defer { lock.unlock() }
    store[LayoutsFile.userDefaultsKey] = data
  }

  override func data(forKey defaultName: String) -> Data? {
    lock.lock()
    defer { lock.unlock() }
    return store[defaultName]
  }

  override func set(_ value: Any?, forKey defaultName: String) {
    lock.lock()
    store[defaultName] = value as? Data
    lock.unlock()
    guard defaultName == LayoutsFile.userDefaultsKey, let data = value as? Data else { return }
    onWrite(data)
  }
}
