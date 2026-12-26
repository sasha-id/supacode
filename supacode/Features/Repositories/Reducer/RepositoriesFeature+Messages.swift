import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

private nonisolated let successMessageDuration: Duration = .seconds(4)

extension RepositoriesFeature {
  /// The messages at the foot of the sidebar, and which list the sidebar shows.
  var messagesReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .showMessage(let message):
        state.messages.updateOrAppend(message)
        let timer = CancelID.messageAutoDismiss(message.id)
        // Only a success leaves by itself: a failure waits until it was read.
        guard message.kind == .success else { return .cancel(id: timer) }
        let clock = clock
        return .run { send in
          try await clock.sleep(for: successMessageDuration)
          await send(.dismissMessage(message.id))
        }
        .cancellable(id: timer, cancelInFlight: true)

      case .dismissMessage(let id):
        state.messages.remove(id: id)
        return .cancel(id: CancelID.messageAutoDismiss(id))

      case .messageActionTapped(let id):
        guard let action = state.messages[id: id]?.action else { return .none }
        return .concatenate(.send(.dismissMessage(id)), Self.effect(of: action))

      case .toggleNotificationsPane:
        state.sidebarPane = state.sidebarPane == .notifications ? .worktrees : .notifications
        return .none

      default:
        return .none
      }
    }
  }

  private static func effect(of action: SidebarMessage.Action) -> Effect<Action> {
    switch action {
    case .showTab(let worktreeID, let tabID):
      let select = Effect<Action>.send(.selectWorktree(worktreeID, focusTerminal: true))
      guard let tabID else { return select }
      return .concatenate(select, .send(.delegate(.selectTerminalTab(worktreeID, tabId: tabID))))
    case .showWorktree(let worktreeID):
      return .send(.selectWorktree(worktreeID, focusTerminal: true))
    case .showFailed:
      return .send(.setStatusFilter(.failed))
    case .editCreation(let worktreeID):
      return .send(.reopenFailedCreation(worktreeID))
    case .archive(let target):
      return .send(.requestArchiveWorktree(target.worktreeID, target.repositoryID))
    case .delete(let target):
      return .send(.requestDeleteSidebarItems([target]))
    case .undoArchive(let targets):
      return .send(.unarchiveWorktrees(targets, open: false))
    case .undoUnarchive(let targets):
      // From a task, for the reason `archiveWorktreeApply` gives.
      return .run { send in
        for target in targets {
          await send(.archiveWorktreeCommit(target.worktreeID, target.repositoryID, archivedAt: target.archivedAt))
        }
      }
    }
  }
}
