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

      case .terminalEvent(
        .notificationReceived(let worktreeID, let surfaceID, let title, let body, let isViewed)):
        var effects: [Effect<Action>] = []
        let isMuted = isViewed && state.settings.muteNotificationsForActiveSurface
        if state.settings.systemNotificationsEnabled && !isMuted {
          let deeplinkURL = surfaceDeeplinkURL(worktreeID: worktreeID, surfaceID: surfaceID)
          effects.append(
            .run { _ in
              await systemNotificationClient.send(title, body, deeplinkURL)
            }
          )
        }
        if state.settings.notificationSound != .never && !state.settings.systemNotificationsEnabled && !isMuted {
          let sound = state.settings.notificationSound
          effects.append(
            .run { _ in
              await notificationSoundClient.play(sound)
            }
          )
        }
        return .merge(effects)

      case .terminalEvent(.notificationIndicatorChanged(let count)):
        state.notificationIndicatorCount = count
        return .none

      default:
        return .none
      }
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
      return .send(.agentPresence(.markRead(surfaces: Set(surfaces))))

    case .markTabRead(let surfaceID):
      return .send(.agentPresence(.markRead(surfaces: [surfaceID])))

    case .markAgentRead(let key):
      return .send(.agentPresence(.markAgentRead(key)))

    case .markAllFinishedRead:
      return .send(.agentPresence(.markAllFinishedRead))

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

extension AppFeature.State {
  var dockBadgeLabel: String? { dockAttentionCount > 0 ? "\(dockAttentionCount)" : nil }
}
