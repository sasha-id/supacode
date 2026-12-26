import AppKit
import ComposableArchitecture
import Foundation
import SupacodeSettingsFeature
import SupacodeSettingsShared

extension AppFeature {
  /// Notifications, the ways to an agent, and marking them read.
  var notificationsReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .jumpToLatestUnread:
        return .send(.repositories(.agentStatus(.showNext)))

      case .repositories(.agentStatus(let action)):
        return agentStatusEffect(action, state: &state)

      // Runs before `agentPresence` takes the event, so the record still holds what was reported before.
      case .agentPresence(.hookEventReceived(let event, _)):
        let activity: AgentPresenceFeature.Activity? =
          switch event.eventName {
          case .awaitingInput: .awaitingInput
          case .error: .error
          default: nil
          }
        return agentAlertEffect(
          SkillAgent(rawValue: event.agent), activity: activity, surfaceID: event.surfaceID, state: state)

      case .agentPresence(.programStatusReceived(let surfaceID, let report, _)):
        return agentAlertEffect(
          report.agent, activity: AgentPresenceFeature.Activity(report.state), surfaceID: surfaceID, state: state)

      case .agentAlertDue(let key, let status, let question):
        return showAgentAlertEffect(key, status: status, question: question, state: state)

      case .terminalEvent(
        .notificationReceived(let worktreeID, let surfaceID, let title, let body, let isViewed)):
        guard state.agentPresence.agents(forSurface: surfaceID).isEmpty else {
          if let effect = questionEffect(body, surfaceID: surfaceID, state: state) { return effect }
          // What an agent sends through a hook comes with its status, which decides. The words it writes to the
          // terminal have no title; they can be a question of an agent that never reports waiting.
          guard title.isEmpty else { return .none }
          return .run { [clock] send in
            try await clock.sleep(for: Self.alertDelay)
            await send(.agentMessageDue(worktreeID, surfaceID: surfaceID, body: body))
          }
          .cancellable(id: AgentAlertID(surfaceID: surfaceID, agent: nil), cancelInFlight: true)
        }
        guard !(isViewed && state.settings.muteNotificationsForActiveSurface) else { return .none }
        return alertEffect(
          worktreeID: worktreeID, surfaceID: surfaceID, event: title, body: body, state: state)

      case .agentMessageDue(let worktreeID, let surfaceID, let body):
        let records = state.agentPresence.records.filter { $0.key.surfaceID == surfaceID }
        let statuses = records.map(\.value.state.status)
        // Waiting and failed have their own alert, and finished has none.
        guard statuses.contains(.working), !statuses.contains(where: \.needsAttention) else { return .none }
        guard !isMuted(surfaceID, state: state) else { return .none }
        let agent = records.count == 1 ? records.first?.key.agent.displayName : nil
        return alertEffect(
          worktreeID: worktreeID, surfaceID: surfaceID, event: agent ?? "", body: body, state: state)

      case .terminalEvent(.notificationIndicatorChanged(let count)):
        state.notificationIndicatorCount = count
        return .none

      default:
        return .none
      }
    }
  }

  /// The question and the end of a turn arrive a moment after the state, so an alert waits for them.
  nonisolated static let alertDelay: Duration = .seconds(1)

  private nonisolated struct AgentAlertID: Hashable, Sendable {
    let surfaceID: UUID
    let agent: SkillAgent?
  }

  private func isMuted(_ surfaceID: UUID, state: State) -> Bool {
    state.settings.muteNotificationsForActiveSurface && terminalClient.isSurfaceViewed(surfaceID)
  }

  /// Agents repeat their state; only a new one alerts.
  private func agentAlertEffect(
    _ agent: SkillAgent?, activity: AgentPresenceFeature.Activity?, surfaceID: UUID, state: State
  ) -> Effect<Action> {
    guard let agent, let activity, activity.isAttention else { return .none }
    let key = AgentPresenceFeature.PresenceKey(agent: agent, surfaceID: surfaceID)
    guard state.agentPresence.records[key]?.activity != activity else { return .none }
    return scheduleAgentAlert(key, status: activity.status)
  }

  private func scheduleAgentAlert(
    _ key: AgentPresenceFeature.PresenceKey, status: ActivityStatus, question: String? = nil
  ) -> Effect<Action> {
    .run { [clock] send in
      try await clock.sleep(for: Self.alertDelay)
      await send(.agentAlertDue(key, status, question: question))
    }
    .cancellable(id: AgentAlertID(surfaceID: key.surfaceID, agent: key.agent), cancelInFlight: true)
  }

  /// Puts the text into the alert that is still held back. Nil when none is, or when two agents of the tab wait and
  /// nothing tells whose question it is.
  private func questionEffect(_ text: String, surfaceID: UUID, state: State) -> Effect<Action>? {
    @Dependency(\.date.now) var now
    let waiting = state.agentPresence.records.filter {
      $0.key.surfaceID == surfaceID && $0.value.state.status == .waiting
    }
    guard !text.isEmpty, waiting.count == 1, let (key, record) = waiting.first, let since = record.state.since,
      Duration.seconds(now.timeIntervalSince(since)) < Self.alertDelay
    else { return nil }
    return scheduleAgentAlert(key, status: .waiting, question: text)
  }

  private func showAgentAlertEffect(
    _ key: AgentPresenceFeature.PresenceKey, status: ActivityStatus, question: String?, state: State
  ) -> Effect<Action> {
    // Gone when the agent went on, was read, or its tab was closed meanwhile.
    guard let item = state.repositories.agentOverview.items.first(where: { $0.id == key && $0.status == status }),
      !isMuted(key.surfaceID, state: state)
    else { return .none }
    let host = state.repositories.sidebarItems[id: item.worktreeID]?.host
    let place = host.map { " on \($0.alias)" } ?? ""
    let isWaiting = status == .waiting
    let event = "\(key.agent.displayName)\(place) \(isWaiting ? "needs you" : "failed")"
    return alertEffect(
      worktreeID: item.worktreeID,
      surfaceID: key.surfaceID,
      event: event,
      body: isWaiting ? question ?? "" : "The session stopped on an error.",
      state: state
    )
  }

  /// A banner, or the app's own sound where banners are off or macOS blocks them.
  private func alertEffect(
    worktreeID: Worktree.ID, surfaceID: UUID, event: String, body: String, state: State
  ) -> Effect<Action> {
    let sound = state.settings.notificationSound
    guard state.settings.systemNotificationsEnabled else {
      guard sound != .never else { return .none }
      return .run { _ in await notificationSoundClient.play(sound) }
    }
    let event = AgentSignal.sanitizeNotificationText(event, max: 200)
    let place = state.repositories.notificationPlace(for: worktreeID)
    let message = SystemNotificationClient.Message(
      title: place ?? event,
      subtitle: place == nil ? "" : event,
      body: AgentSignal.sanitizeNotificationText(body, max: 1000),
      threadID: worktreeID.rawValue,
      deeplinkURL: surfaceDeeplinkURL(worktreeID: worktreeID, surfaceID: surfaceID)
    )
    return .run { _ in
      let isShown = await systemNotificationClient.send(message)
      guard !isShown, sound != .never else { return }
      await notificationSoundClient.play(sound)
    }
  }

  /// Keeps the one number, shown in the Dock and the menu bar, on the agents
  /// that wait or failed. There is none while the list is switched off.
  var dockBadgeReducer: some Reducer<State, Action> {
    Reduce { state, _ in
      let count = state.settings.inAppNotificationsEnabled ? state.repositories.agentOverview.attentionCount : 0
      guard state.dockAttentionCount != count else { return .none }
      state.dockAttentionCount = count
      return .run { @MainActor [label = state.dockBadgeLabel] _ in
        NSApplication.shared.dockTile.badgeLabel = label
      }
    }
  }

  private func agentStatusEffect(
    _ action: RepositoriesFeature.AgentStatusAction,
    state: inout State
  ) -> Effect<Action> {
    switch action {
    case .markWorktreesRead(let worktreeIDs):
      let surfaces = worktreeIDs.flatMap { state.repositories.sidebarItems[id: $0]?.surfaceIDs ?? [] }
      return .merge(
        .send(.agentPresence(.markRead(surfaces: Set(surfaces)))),
        markMessagesReadEffect(Set(surfaces), state: state))

    case .markTabRead(let surfaceID):
      return .send(.agentPresence(.markRead(surfaces: [surfaceID])))

    case .markAgentRead(let key):
      return .merge(
        .send(.agentPresence(.markAgentRead(key))),
        markMessagesReadEffect([key.surfaceID], state: state))

    case .markAllFinishedRead:
      let surfaces = state.repositories.agentOverview.items(.finished).map(\.agent.surfaceID)
      return .merge(
        .send(.agentPresence(.markAllFinishedRead)),
        markMessagesReadEffect(Set(surfaces), state: state))

    case .show(let worktreeID, let surfaceID):
      return showAgentEffect(worktreeID: worktreeID, surfaceID: surfaceID, state: state)

    case .showNext, .showPrevious:
      let overview = state.repositories.agentOverview
      let selected = state.repositories.selectedWorktreeID.flatMap { terminalClient.selectedSurfaceID($0) }
      let current =
        overview.items.first { $0.agent.surfaceID == selected }
        ?? state.lastShownAgent.flatMap { $0.agent.surfaceID == selected ? $0 : nil }
      let target = action == .showNext ? overview.next(after: current) : overview.previous(before: current)
      guard let target else { return .none }
      state.lastShownAgent = target
      return showAgentEffect(worktreeID: target.worktreeID, surfaceID: target.agent.surfaceID, state: state)
    }
  }

  /// What an agent said is read with it; else its tab would come back as unread in Earlier.
  private func markMessagesReadEffect(_ surfaces: Set<UUID>, state: State) -> Effect<Action> {
    var unread: [(worktreeID: Worktree.ID, messageID: UUID)] = []
    for row in state.repositories.sidebarItems {
      for message in row.notifications where !message.isRead && surfaces.contains(message.surfaceID) {
        unread.append((worktreeID: row.id, messageID: message.id))
      }
    }
    guard !unread.isEmpty else { return .none }
    return .run { @MainActor [unread] _ in
      for message in unread { terminalClient.markNotificationRead(message.worktreeID, message.messageID) }
    }
  }

  private func showAgentEffect(
    worktreeID: Worktree.ID,
    surfaceID: UUID,
    state: State
  ) -> Effect<Action> {
    guard let worktree = state.repositories.worktree(for: worktreeID) else { return .none }
    return .merge(
      .send(.repositories(.selectWorktree(worktreeID, focusTerminal: true))),
      .run { _ in
        guard let tabID = await terminalClient.tabID(worktreeID, surfaceID) else { return }
        await terminalClient.send(.focusSurface(worktree, tabID: tabID, surfaceID: surfaceID))
      }
    )
  }
}

extension RepositoriesFeature.State {
  /// "ledger-api / monthly-statements". macOS cuts a long title at its end, which tells the names apart.
  func notificationPlace(for worktreeID: Worktree.ID) -> String? {
    guard let row = sidebarItems[id: worktreeID] else { return nil }
    let own = SidebarDisplayName.resolved(custom: row.customTitle, fallback: nil)
    let name = Self.shortPlaceName(own ?? (row.isFolder ? row.name : row.branchName))
    guard !row.isFolder, let repository = repositoryName(for: row.repositoryID) else { return name }
    return "\(Self.shortPlaceName(repository)) / \(name)"
  }

  private static func shortPlaceName(_ name: String) -> String {
    let name = AgentSignal.sanitizeNotificationText(name, max: 200)
    let short = KitNameShortener.shorten(name, tail: KitNameShortener.tailLength(of: name), width: 22) {
      CGFloat($0.count)
    }
    return short.prefix + short.rest
  }
}

extension AppFeature.State {
  var dockBadgeLabel: String? { dockAttentionCount > 0 ? "\(dockAttentionCount)" : nil }
}
