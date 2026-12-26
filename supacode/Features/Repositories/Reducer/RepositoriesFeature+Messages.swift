import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

private nonisolated let successMessageDuration: Duration = .seconds(4)

extension RepositoriesFeature.State {
  mutating func show(_ message: SidebarMessage) {
    // Commands share these places. An unread failure moves out of the way of the next command.
    if [SidebarMessage.operationID, SidebarMessage.imageUploadID].contains(message.id) {
      let moved = { (old: SidebarMessage) in
        SidebarMessage.failure(old.title, subject: old.subject, detail: old.detail, action: old.action)
      }
      if let unread = messages[id: message.id], unread.kind == .failure { messages.updateOrAppend(moved(unread)) }
      if message.kind == .failure { messages.remove(id: moved(message).id) }
    }
    messages.updateOrAppend(message)
    joinFailures(after: message)
  }

  /// With the failures told in messages whose row is not counted as failed already.
  var statusCountsWithMessages: StatusCounts {
    var counts = statusCounts
    for message in messages where message.kind == .failure {
      switch message.action {
      case .showTab(let id, _), .editCreation(let id):
        if !failedRowIDs.contains(id) { counts.add(.failed) }
      case .showFailed:
        if failedRowIDs.isEmpty { counts.add(.failed) }
      default:
        counts.add(.failed)
      }
    }
    return counts
  }

  /// Three worktrees that failed make one message. Each row keeps what happened to it.
  private mutating func joinFailures(after message: SidebarMessage) {
    guard message.kind == .failure, case .showTab(let worktreeID, _) = message.action,
      sidebarItems[id: worktreeID]?.failure != nil
    else { return }
    let failed = sidebarItems.filter { $0.failure != nil && !$0.isFailedCreation }
    guard failed.count >= 3 else { return }
    let worktreeIDs = Set(failed.map(\.id))
    messages.removeAll { shown in
      guard shown.kind == .failure, case .showTab(let id, _) = shown.action else { return false }
      return worktreeIDs.contains(id)
    }
    let repositoryCount = Set(failed.map(\.repositoryID)).count
    messages.updateOrAppend(
      SidebarMessage(
        id: SidebarMessage.failedWorktreesID,
        kind: .failure,
        title: "\(failed.count) worktrees failed",
        detail: repositoryCount == 1 ? "In one repository" : "In \(repositoryCount) repositories",
        action: .showFailed
      )
    )
  }
}

extension RepositoriesFeature {
  /// The messages at the foot of the sidebar, and which list the sidebar shows.
  var messagesReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .showMessage(let message):
        state.show(message)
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
