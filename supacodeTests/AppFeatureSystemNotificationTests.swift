import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import Testing

@testable import SupacodeSettingsFeature
@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct AppFeatureSystemNotificationTests {
  @Test(.dependencies) func firstTimeDeniedTurnsSystemNotificationsBackOffWithAlert() async {
    let storage = SettingsTestStorage()
    let authorizationRequests = LockIsolated(0)
    let store = withDependencies {
      $0.settingsFileStorage = storage.storage
    } operation: {
      TestStore(initialState: AppFeature.State()) {
        AppFeature()
      } withDependencies: {
        $0.systemNotificationClient.authorizationStatus = { .notDetermined }
        $0.systemNotificationClient.requestAuthorization = {
          authorizationRequests.withValue { $0 += 1 }
          return SystemNotificationClient.AuthorizationRequestResult(
            granted: false,
            errorMessage: "Mock request error"
          )
        }
      }
    }
    store.exhaustivity = .off

    await store.send(.settings(.binding(.set(\.systemNotificationsEnabled, true)))) {
      $0.settings.systemNotificationsEnabled = true
    }
    await store.receive(\.systemNotificationsPermissionFailed)
    await store.receive(\.settings.setSystemNotificationsEnabled) {
      $0.settings.systemNotificationsEnabled = false
    }
    let expectedAlert = AlertState<SettingsFeature.Alert> {
      TextState("Enable Notifications in System Settings")
    } actions: {
      ButtonState(action: .openSystemNotificationSettings) {
        TextState("Open System Settings")
      }
      ButtonState(role: .cancel, action: .dismiss) {
        TextState("Cancel")
      }
    } message: {
      TextState("Supacode cannot send system notifications.\n\nError: Mock request error")
    }
    await store.receive(\.settings.showNotificationPermissionAlert) {
      $0.settings.alert = expectedAlert
    }

    #expect(authorizationRequests.value == 1)
    #expect(store.state.settings.systemNotificationsEnabled == false)
    #expect(store.state.settings.alert == expectedAlert)
  }

  @Test(.dependencies) func deniedStatusShowsAlertAndOpensSystemSettings() async {
    let storage = SettingsTestStorage()
    let authorizationRequests = LockIsolated(0)
    let openedSettings = LockIsolated(0)
    let store = withDependencies {
      $0.settingsFileStorage = storage.storage
    } operation: {
      TestStore(initialState: AppFeature.State()) {
        AppFeature()
      } withDependencies: {
        $0.systemNotificationClient.authorizationStatus = { .denied }
        $0.systemNotificationClient.requestAuthorization = {
          authorizationRequests.withValue { $0 += 1 }
          return SystemNotificationClient.AuthorizationRequestResult(
            granted: false,
            errorMessage: "Mock request error"
          )
        }
        $0.systemNotificationClient.openSettings = {
          openedSettings.withValue { $0 += 1 }
        }
      }
    }
    store.exhaustivity = .off

    await store.send(.settings(.binding(.set(\.systemNotificationsEnabled, true)))) {
      $0.settings.systemNotificationsEnabled = true
    }
    await store.receive(\.systemNotificationsPermissionFailed)
    await store.receive(\.settings.setSystemNotificationsEnabled) {
      $0.settings.systemNotificationsEnabled = false
    }
    let expectedAlert = AlertState<SettingsFeature.Alert> {
      TextState("Enable Notifications in System Settings")
    } actions: {
      ButtonState(action: .openSystemNotificationSettings) {
        TextState("Open System Settings")
      }
      ButtonState(role: .cancel, action: .dismiss) {
        TextState("Cancel")
      }
    } message: {
      TextState("Supacode cannot send system notifications.\n\nError: Authorization status is denied.")
    }
    await store.receive(\.settings.showNotificationPermissionAlert) {
      $0.settings.alert = expectedAlert
    }

    #expect(authorizationRequests.value == 0)
    #expect(store.state.settings.systemNotificationsEnabled == false)
    #expect(store.state.settings.alert == expectedAlert)

    await store.send(.settings(.alert(.presented(.openSystemNotificationSettings)))) {
      $0.settings.alert = nil
    }
    await store.finish()
    #expect(openedSettings.value == 1)
  }

  @Test(.dependencies) func notificationReceivedSendsSystemNotificationWhenEnabled() async {
    var globalSettings = GlobalSettings.default
    globalSettings.systemNotificationsEnabled = true
    let sends = LockIsolated<[(String, String)]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        settings: SettingsFeature.State(settings: globalSettings)
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.systemNotificationClient.send = { message in
        sends.withValue { $0.append((message.title, message.body)) }
        return true
      }
      $0.terminalClient.tabID = { _, _ in nil }
    }
    store.exhaustivity = .off

    await store.send(
      .terminalEvent(
        .notificationReceived(
          worktreeID: "/tmp/repo/wt-1",
          surfaceID: UUID(),
          title: "Done",
          body: "Build succeeded",
          isViewed: false
        )
      )
    )
    await store.finish()

    #expect(sends.value.count == 1)
    #expect(sends.value.first?.0 == "Done")
    #expect(sends.value.first?.1 == "Build succeeded")
  }

  @Test(.dependencies) func notificationReceivedSkipsSystemNotificationWhenSurfaceIsViewed() async {
    var globalSettings = GlobalSettings.default
    globalSettings.systemNotificationsEnabled = true
    let sends = LockIsolated(0)
    let store = TestStore(
      initialState: AppFeature.State(
        settings: SettingsFeature.State(settings: globalSettings)
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.systemNotificationClient.send = { _ in
        sends.withValue { $0 += 1 }
        return true
      }
      $0.terminalClient.tabID = { _, _ in nil }
    }
    store.exhaustivity = .off

    await store.send(
      .terminalEvent(
        .notificationReceived(
          worktreeID: "/tmp/repo/wt-1",
          surfaceID: UUID(),
          title: "Done",
          body: "Build succeeded",
          isViewed: true
        )
      )
    )
    await store.finish()

    #expect(sends.value == 0)
  }

  @Test(.dependencies) func notificationReceivedSendsSystemNotificationForViewedSurfaceWhenMuteDisabled()
    async
  {
    var globalSettings = GlobalSettings.default
    globalSettings.systemNotificationsEnabled = true
    globalSettings.muteNotificationsForActiveSurface = false
    let sends = LockIsolated(0)
    let store = TestStore(
      initialState: AppFeature.State(
        settings: SettingsFeature.State(settings: globalSettings)
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.systemNotificationClient.send = { _ in
        sends.withValue { $0 += 1 }
        return true
      }
      $0.terminalClient.tabID = { _, _ in nil }
    }
    store.exhaustivity = .off

    await store.send(
      .terminalEvent(
        .notificationReceived(
          worktreeID: "/tmp/repo/wt-1",
          surfaceID: UUID(),
          title: "Done",
          body: "Build succeeded",
          isViewed: true
        )
      )
    )
    await store.finish()

    #expect(sends.value == 1)
  }

  @Test(.dependencies) func notificationReceivedPlaysLocalSoundForViewedSurfaceWhenMuteDisabled() async {
    var globalSettings = GlobalSettings.default
    globalSettings.systemNotificationsEnabled = false
    globalSettings.notificationSound = .hero
    globalSettings.muteNotificationsForActiveSurface = false
    let plays = LockIsolated(0)
    let store = TestStore(
      initialState: AppFeature.State(
        settings: SettingsFeature.State(settings: globalSettings)
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.notificationSoundClient.play = { _ in
        plays.withValue { $0 += 1 }
      }
    }
    store.exhaustivity = .off

    await store.send(
      .terminalEvent(
        .notificationReceived(
          worktreeID: "/tmp/repo/wt-1",
          surfaceID: UUID(),
          title: "Done",
          body: "Build succeeded",
          isViewed: true
        )
      )
    )
    await store.finish()

    #expect(plays.value == 1)
  }

  @Test(.dependencies) func notificationReceivedSkipsLocalSoundWhenSurfaceIsViewed() async {
    var globalSettings = GlobalSettings.default
    globalSettings.systemNotificationsEnabled = false
    globalSettings.notificationSound = .hero
    let plays = LockIsolated(0)
    let store = TestStore(
      initialState: AppFeature.State(
        settings: SettingsFeature.State(settings: globalSettings)
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.notificationSoundClient.play = { _ in
        plays.withValue { $0 += 1 }
      }
    }
    store.exhaustivity = .off

    await store.send(
      .terminalEvent(
        .notificationReceived(
          worktreeID: "/tmp/repo/wt-1",
          surfaceID: UUID(),
          title: "Done",
          body: "Build succeeded",
          isViewed: true
        )
      )
    )
    await store.finish()

    #expect(plays.value == 0)
  }

  @Test(.dependencies) func notificationReceivedSkipsBothChannelsForViewedSurface() async {
    var globalSettings = GlobalSettings.default
    globalSettings.systemNotificationsEnabled = true
    globalSettings.notificationSound = .hero
    // muteNotificationsForActiveSurface defaults to true; the muted banner must
    // not leak into the sound fallback.
    let sends = LockIsolated(0)
    let plays = LockIsolated(0)
    let store = TestStore(
      initialState: AppFeature.State(
        settings: SettingsFeature.State(settings: globalSettings)
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.systemNotificationClient.send = { _ in
        sends.withValue { $0 += 1 }
        return true
      }
      $0.notificationSoundClient.play = { _ in
        plays.withValue { $0 += 1 }
      }
      $0.terminalClient.tabID = { _, _ in nil }
    }
    store.exhaustivity = .off

    await store.send(
      .terminalEvent(
        .notificationReceived(
          worktreeID: "/tmp/repo/wt-1",
          surfaceID: UUID(),
          title: "Done",
          body: "Build succeeded",
          isViewed: true
        )
      )
    )
    await store.finish()

    #expect(sends.value == 0)
    #expect(plays.value == 0)
  }

  @Test(.dependencies) func notificationReceivedSkipsLocalSoundWhenSystemNotificationsEnabled() async {
    var globalSettings = GlobalSettings.default
    globalSettings.systemNotificationsEnabled = true
    let plays = LockIsolated(0)
    let store = TestStore(
      initialState: AppFeature.State(
        settings: SettingsFeature.State(settings: globalSettings)
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.notificationSoundClient.play = { _ in
        plays.withValue { $0 += 1 }
      }
      $0.systemNotificationClient.send = { _ in true }
      $0.terminalClient.tabID = { _, _ in nil }
    }
    store.exhaustivity = .off

    await store.send(
      .terminalEvent(
        .notificationReceived(
          worktreeID: "/tmp/repo/wt-1",
          surfaceID: UUID(),
          title: "Done",
          body: "Build succeeded",
          isViewed: false
        )
      )
    )
    await store.finish()

    #expect(plays.value == 0)
  }

  @Test(.dependencies) func notificationReceivedPlaysLocalSoundWhenSystemNotificationsDisabled() async {
    var globalSettings = GlobalSettings.default
    globalSettings.systemNotificationsEnabled = false
    globalSettings.notificationSound = .funk
    let plays = LockIsolated<[NotificationSound]>([])
    let sends = LockIsolated(0)
    let store = TestStore(
      initialState: AppFeature.State(
        settings: SettingsFeature.State(settings: globalSettings)
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.notificationSoundClient.play = { sound in
        plays.withValue { $0.append(sound) }
      }
      $0.systemNotificationClient.send = { _ in
        sends.withValue { $0 += 1 }
        return true
      }
    }
    store.exhaustivity = .off

    await store.send(
      .terminalEvent(
        .notificationReceived(
          worktreeID: "/tmp/repo/wt-1",
          surfaceID: UUID(),
          title: "Done",
          body: "Build succeeded",
          isViewed: false
        )
      )
    )
    await store.finish()

    #expect(plays.value == [.funk])
    #expect(sends.value == 0)
  }

  @Test(.dependencies) func notificationReceivedSkipsLocalSoundWhenNever() async {
    var globalSettings = GlobalSettings.default
    globalSettings.systemNotificationsEnabled = false
    globalSettings.notificationSound = .never
    let plays = LockIsolated<[NotificationSound]>([])
    let sends = LockIsolated(0)
    let store = TestStore(
      initialState: AppFeature.State(
        settings: SettingsFeature.State(settings: globalSettings)
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.notificationSoundClient.play = { sound in
        plays.withValue { $0.append(sound) }
      }
      $0.systemNotificationClient.send = { _ in
        sends.withValue { $0 += 1 }
        return true
      }
    }
    store.exhaustivity = .off

    await store.send(
      .terminalEvent(
        .notificationReceived(
          worktreeID: "/tmp/repo/wt-1",
          surfaceID: UUID(),
          title: "Done",
          body: "Build succeeded",
          isViewed: false
        )
      )
    )
    await store.finish()

    #expect(plays.value.isEmpty)
    #expect(sends.value == 0)
  }
}

/// Banners for agents: only one that waits or failed, named by its place.
@MainActor
struct AgentAlertTests {
  typealias Message = SystemNotificationClient.Message

  private static let worktreeID = WorktreeID("/tmp/ledger-api/monthly-statements")
  private let surfaceID = UUID()
  private let clock = TestClock()
  private let now = LockIsolated(Date(timeIntervalSince1970: 100))
  private let sent = LockIsolated<[Message]>([])
  private let plays = LockIsolated(0)

  private func makeStore(
    _ activity: AgentPresenceFeature.Activity,
    viewed: Bool = false,
    isBlocked: Bool = false,
    branch: String = "monthly-statements",
    host: RemoteHost? = nil,
    question: String? = nil
  ) -> TestStoreOf<AppFeature> {
    let root = URL(fileURLWithPath: "/tmp/ledger-api")
    let worktree = Worktree(
      id: Self.worktreeID, name: branch, detail: "",
      workingDirectory: URL(fileURLWithPath: Self.worktreeID.rawValue), repositoryRootURL: root)
    let repository = Repository(id: "/tmp/ledger-api", rootURL: root, name: "ledger-api", worktrees: [worktree])
    var repositories = RepositoriesFeature.State(reconciledRepositories: [repository])
    var presence = AgentPresenceFeature.State()
    presence.bySurface[surfaceID] = [.codex]
    presence.records[.init(agent: .codex, surfaceID: surfaceID)] = .init(
      activity: activity, pids: [42], since: Date(timeIntervalSince1970: 1))
    repositories.sidebarItems[id: Self.worktreeID]?.surfaceIDs = [surfaceID]
    repositories.sidebarItems[id: Self.worktreeID]?.agentSnapshot = presence.rowSnapshot(across: [surfaceID])
    if let question {
      let message = WorktreeTerminalNotification(
        surfaceID: surfaceID, title: "", body: question, createdAt: Date(timeIntervalSince1970: 100), isRead: false)
      repositories.sidebarItems[id: Self.worktreeID]?.notifications = [message]
    }
    repositories.reconcileSidebarForTesting()
    repositories.sidebarItems[id: Self.worktreeID]?.host = host
    var settings = GlobalSettings.default
    settings.systemNotificationsEnabled = true
    var state = AppFeature.State(repositories: repositories, settings: SettingsFeature.State(settings: settings))
    state.agentPresence = presence
    let store = TestStore(initialState: state) {
      AppFeature()
    } withDependencies: { [clock, now, sent, plays] in
      $0.continuousClock = clock
      $0.date = DateGenerator { now.value }
      $0.terminalClient.markLayoutsDirty = { _ in }
      $0.terminalClient.tabID = { _, _ in nil }
      $0.terminalClient.isSurfaceViewed = { _ in viewed }
      $0.systemNotificationClient.send = { message in
        sent.withValue { $0.append(message) }
        return !isBlocked
      }
      $0.notificationSoundClient.play = { _ in plays.withValue { $0 += 1 } }
    }
    store.exhaustivity = .off
    return store
  }

  private func report(_ name: String, in store: TestStoreOf<AppFeature>) async throws {
    let json = """
      {"event": "\(name)", "v": 1, "agent": "codex", "surface_id": "\(surfaceID)", "pid": 42}
      """
    let event = try JSONDecoder().decode(AgentHookEvent.self, from: Data(json.utf8))
    await store.send(.terminalEvent(.agentHookEventReceived(event)))
  }

  private func say(title: String, _ body: String, in store: TestStoreOf<AppFeature>) async {
    await store.send(
      .terminalEvent(
        .notificationReceived(
          worktreeID: Self.worktreeID, surfaceID: surfaceID, title: title, body: body, isViewed: false)))
  }

  private func settle(_ store: TestStoreOf<AppFeature>) async {
    await clock.advance(by: .seconds(2))
    now.withValue { $0 += 2 }
    await store.finish()
    await store.skipReceivedActions()
  }

  @Test(.dependencies) func titleNamesPlace() async throws {
    // The list holds no message, as when notifications in the app are off.
    let store = makeStore(.busy)
    try await report("awaiting_input", in: store)
    await say(title: "Codex", "Which rounding rule?\nLine or total?", in: store)
    await settle(store)

    let message = try #require(sent.value.first)
    #expect(sent.value.count == 1)
    #expect(message.title == "ledger-api / monthly-statements")
    #expect(message.subtitle == "Codex needs you")
    #expect(message.body == "Which rounding rule? Line or total?")
    #expect(plays.value == 0)
  }

  @Test(.dependencies) func aQuestionTheAgentReportsItselfGivesOneBanner() async throws {
    let store = makeStore(.busy)
    let blocked = ProgramStatusReport(
      state: .blocked, agent: .codex, kind: .permission, message: "Allow running “npm install”?")
    await store.send(.terminalEvent(.programStatusReceived(surfaceID: surfaceID, report: blocked)))
    await say(title: "Codex", "Allow running “npm install”?", in: store)
    await settle(store)
    // The same request again: as text, through a hook, and in other words.
    await say(title: "", "Approval requested: npm install", in: store)
    try await report("awaiting_input", in: store)
    let reworded = ProgramStatusReport(state: .blocked, agent: .codex, kind: .permission, message: "npm install")
    await store.send(.terminalEvent(.programStatusReceived(surfaceID: surfaceID, report: reworded)))
    await settle(store)

    #expect(sent.value.map(\.subtitle) == ["Codex needs you"])
    #expect(sent.value.map(\.body) == ["Allow running “npm install”?"])
  }

  @Test(.dependencies) func anErrorTheAgentReportsItselfAlerts() async {
    let store = makeStore(.busy)
    let failed = ProgramStatusReport(state: .error, agent: .codex)
    await store.send(.terminalEvent(.programStatusReceived(surfaceID: surfaceID, report: failed)))
    await settle(store)

    #expect(sent.value.map(\.subtitle) == ["Codex failed"])
  }

  @Test(.dependencies) func withoutAQuestionTheBodyIsEmpty() async throws {
    let store = makeStore(.busy, host: RemoteHost(alias: "build-box"))
    try await report("awaiting_input", in: store)
    await settle(store)

    #expect(sent.value.map(\.subtitle) == ["Codex on build-box needs you"])
    #expect(sent.value.map(\.body) == [""])
  }

  @Test(.dependencies) func aLongNameKeepsItsEnd() async throws {
    let store = makeStore(.busy, branch: "legend-panel-docks-behind-the-toolbar")
    try await report("awaiting_input", in: store)
    await settle(store)

    let title = try #require(sent.value.first?.title)
    #expect(title.hasPrefix("ledger-api / legend"))
    #expect(title.contains("…"))
    #expect(title.hasSuffix("toolbar"))
  }

  @Test(.dependencies) func failedAlerts() async throws {
    let store = makeStore(.busy)
    try await report("error", in: store)
    await say(title: "Agent error", "Session stopped on an error", in: store)
    await settle(store)

    #expect(sent.value.map(\.subtitle) == ["Codex failed"])
    #expect(sent.value.map(\.body) == ["The session stopped on an error."])
  }

  @Test(.dependencies) func finishedIsSilent() async throws {
    let store = makeStore(.busy)
    // The last words of a turn come through the hook, or from the agent itself.
    await say(title: "Codex", "All tests pass.", in: store)
    await say(title: "", "Agent turn complete", in: store)
    try await report("idle", in: store)
    await settle(store)

    #expect(sent.value.isEmpty)
    #expect(plays.value == 0)
  }

  @Test(.dependencies) func theLastWordsOfATurnAreSilentAlsoWhenTheAgentGoesOn() async throws {
    let store = makeStore(.busy)
    await say(title: "Codex", "All tests pass.", in: store)
    // Not `settle`: no alert is even held back, so there is no action to skip.
    await clock.advance(by: .seconds(2))
    await store.finish()

    #expect(sent.value.isEmpty)
  }

  @Test(.dependencies) func anAgentThatOnlyWritesToItsTerminalStillAlerts() async throws {
    let store = makeStore(.busy)
    await say(title: "", "Approval requested: npm install", in: store)
    await settle(store)

    #expect(sent.value.map(\.subtitle) == ["Codex"])
    #expect(sent.value.map(\.body) == ["Approval requested: npm install"])
  }

  @Test(.dependencies) func aWaitThatEndedAtOnceIsSilent() async throws {
    let store = makeStore(.busy)
    try await report("awaiting_input", in: store)
    try await report("busy", in: store)
    await settle(store)

    #expect(sent.value.isEmpty)
  }

  @Test(.dependencies) func aRepeatedReportAlertsOnce() async throws {
    let store = makeStore(.busy)
    try await report("awaiting_input", in: store)
    await settle(store)
    try await report("awaiting_input", in: store)
    await settle(store)

    #expect(sent.value.count == 1)
  }

  @Test(.dependencies) func mutedForVisibleTab() async throws {
    let store = makeStore(.busy, viewed: true)
    try await report("awaiting_input", in: store)
    await settle(store)

    #expect(sent.value.isEmpty)
    #expect(plays.value == 0)
  }

  @Test(.dependencies) func oneThreadPerWorktree() async throws {
    let store = makeStore(.busy)
    try await report("awaiting_input", in: store)
    await settle(store)
    try await report("busy", in: store)
    try await report("error", in: store)
    await settle(store)

    #expect(sent.value.map(\.threadID) == [Self.worktreeID.rawValue, Self.worktreeID.rawValue])
  }

  @Test(.dependencies) func aBlockedBannerBecomesASound() async throws {
    let store = makeStore(.busy, isBlocked: true)
    try await report("awaiting_input", in: store)
    await settle(store)

    #expect(plays.value == 1)
  }

  @Test(.dependencies) func whatIsMarkedAsReadIsNotUnreadInEarlier() async throws {
    let marked = LockIsolated<[UUID]>([])
    let waiting = makeStore(.awaitingInput, question: "Which rounding rule?")
    let finished = makeStore(.busy, question: "All tests pass.")
    for store in [waiting, finished] {
      store.dependencies.terminalClient.markNotificationRead = { _, id in marked.withValue { $0.append(id) } }
    }
    let key = AgentPresenceFeature.PresenceKey(agent: .codex, surfaceID: surfaceID)
    await waiting.send(.repositories(.agentStatus(.markAgentRead(key))))
    await settle(waiting)
    try await report("idle", in: finished)
    await settle(finished)
    await finished.send(.repositories(.agentStatus(.markAllFinishedRead)))
    await settle(finished)

    let messages = [waiting, finished].flatMap { store in
      store.state.repositories.sidebarItems[id: Self.worktreeID]?.notifications.map(\.id) ?? []
    }
    #expect(messages.count == 2)
    #expect(marked.value == messages)
  }
}
