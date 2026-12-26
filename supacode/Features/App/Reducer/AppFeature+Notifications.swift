import AppKit
import ComposableArchitecture
import Foundation
import SupacodeSettingsFeature
import SupacodeSettingsShared

private nonisolated let jumpLogger = SupaLogger("JumpToLatestUnread")

extension AppFeature {
  /// Notifications, the ways to an agent, and marking them read.
  var notificationsReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .jumpToLatestUnread:
        guard let location = terminalClient.latestUnreadNotification() else {
          jumpLogger.debug("jumpToLatestUnread invoked with no unread notifications.")
          return .none
        }
        guard let worktree = state.repositories.worktree(for: location.worktreeID) else {
          jumpLogger.warning(
            "jumpToLatestUnread: worktree \(location.worktreeID) vanished between notification lookup and dispatch."
          )
          return .none
        }
        // `.merge` is safe here: `focusSurface` carries the `Worktree`
        // explicitly, so it does not depend on `selectWorktree` landing
        // first. `.concatenate` would serialize unnecessarily.
        return .merge(
          .send(.repositories(.selectWorktree(location.worktreeID, focusTerminal: true))),
          .run { _ in
            await terminalClient.send(
              .focusSurface(worktree, tabID: location.tabID, surfaceID: location.surfaceID)
            )
            await terminalClient.markNotificationRead(location.worktreeID, location.notificationID)
          }
        )

      case .menuBarWorktreeSelected(let rawWorktreeID):
        // The menu snapshots its rows when it opens, so a pending id can have
        // materialized under its real id before the click lands.
        let worktreeID = state.repositories.resolvedWorktreeID(for: rawWorktreeID)
        // The worktree can also be archived or deleted outright. Surface the
        // app anyway: in menu bar mode a dead click is indistinguishable from
        // a hang. Pinned still-creating rows select like sidebar rows.
        guard
          state.repositories.worktree(for: worktreeID) != nil
            || state.repositories.pendingWorktree(for: worktreeID) != nil
        else {
          jumpLogger.warning(
            "menuBarWorktreeSelected: worktree \(worktreeID) vanished between menu render and click."
          )
          return .run { @MainActor _ in _ = appLifecycleClient.surfaceMainWindow() }
        }
        return .merge(
          .send(.repositories(.selectWorktree(worktreeID, focusTerminal: true))),
          .run { @MainActor _ in _ = appLifecycleClient.surfaceMainWindow() }
        )

      case .repositories(.agentStatus(let action)):
        return agentStatusEffect(action, state: &state)

      case .markAllNotificationsRead:
        return .run { _ in await terminalClient.markAllNotificationsRead() }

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

  /// Keeps the Dock number on the agents that wait or failed.
  var dockBadgeReducer: some Reducer<State, Action> {
    Reduce { state, _ in
      let count = state.repositories.agentOverview.attentionCount
      guard state.dockAttentionCount != count else { return .none }
      state.dockAttentionCount = count
      return .run { @MainActor _ in
        NSApplication.shared.dockTile.badgeLabel = count > 0 ? "\(count)" : nil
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
