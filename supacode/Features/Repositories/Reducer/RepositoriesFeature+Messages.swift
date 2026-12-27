import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

private nonisolated let successMessageDuration: Duration = .seconds(4)

extension RepositoriesFeature.State {
  mutating func show(_ message: SidebarMessage) {
    if message.kind != .progress { messages.remove(id: message.id.running) }
    messages.updateOrAppend(message)
  }

  /// What failed there is gone with it.
  mutating func forgetFailures(of worktreeIDs: [Worktree.ID]) {
    let gone = Set(worktreeIDs)
    messages.removeAll { $0.kind == .failure && $0.id.worktreeID.map(gone.contains) == true }
  }

  /// With the targets of the failures told in messages, each counted once.
  var statusCountsWithMessages: StatusCounts {
    var counts = statusCounts
    let targets = Set(
      messages.filter { $0.kind == .failure }.map { $0.id.target.map { SidebarMessage.ID("", $0) } ?? $0.id })
    for target in targets where target.worktreeID.map(failedRowIDs.contains) != true { counts.add(.failed) }
    return counts
  }

  /// Three worktrees that are marked failed make one message. Each keeps its own behind it.
  var shownMessages: [SidebarMessage] {
    let joined = joinedFailures
    let worktreeIDs = Set(joined.compactMap(\.id.worktreeID))
    guard worktreeIDs.count >= 3 else { return messages.elements }
    let repositoryCount = Set(worktreeIDs.compactMap { repositoryID(containing: $0) }).count
    let one = SidebarMessage(
      id: SidebarMessage.failedWorktreesID,
      kind: .failure,
      title: "\(worktreeIDs.count) worktrees failed",
      detail: repositoryCount == 1 ? "In one repository" : "In \(repositoryCount) repositories",
      action: .showFailed
    )
    return messages.elements.filter { !joined.contains($0) } + [one]
  }

  fileprivate var joinedFailures: [SidebarMessage] {
    messages.elements.filter { message in
      guard message.kind == .failure, case .showTab(let id, _) = message.action else { return false }
      return failedRowIDs.contains(id)
    }
  }

  /// With the repository when another one has a worktree of the same name.
  func place(of worktreeID: Worktree.ID) -> SidebarMessage.Subject? {
    guard let worktree = worktree(for: worktreeID) else { return nil }
    let name = rowName(of: worktree)
    guard let own = repositoryID(containing: worktreeID),
      repositories.contains(where: { $0.id != own && $0.worktrees.contains { rowName(of: $0) == name } })
    else { return .init(name) }
    return .init(name, in: repositoryName(for: own))
  }

  private func rowName(of worktree: Worktree) -> String {
    SidebarDisplayName.resolved(custom: sidebarItems[id: worktree.id]?.customTitle, fallback: worktree.name)
      ?? worktree.name
  }

  /// Why the button leads nowhere: what it names can be gone since.
  fileprivate func reasonNotToShow(_ action: SidebarMessage.Action) -> String? {
    switch action {
    case .showTab(let id, _), .showWorktree(let id):
      if worktree(for: id) == nil { return "This worktree is not in the sidebar now." }
      let isArchived = isWorktreeArchived(id) && sidebarItems[id: id]?.lifecycle != .deletingScript
      return isArchived ? "This worktree is archived." : nil
    case .archive(let target, let mergedBranch):
      guard let branch = worktree(for: target.worktreeID)?.name, branch != mergedBranch else { return nil }
      return "Another branch is checked out in this worktree now. Nothing was archived."
    default:
      return nil
    }
  }

  enum AttentionTarget { case agent, messages, failedList }

  /// Where the number of what waits or failed leads.
  func attentionTarget(isSidebarHidden: Bool) -> AttentionTarget {
    if isSidebarHidden, messages.contains(where: { $0.kind == .failure }) { return .messages }
    // A script that failed is no agent.
    return !failedRowIDs.isEmpty && agentOverview.attentionCount == 0 ? .failedList : .agent
  }
}

extension RepositoriesFeature {
  /// The messages at the foot of the sidebar, and which list the sidebar shows.
  var messagesReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .showMessage(var message):
        // Others say it in their title already.
        if message.subject == nil, Self.pullRequestWorks.contains(message.id.work) {
          message.subject = message.id.worktreeID.flatMap { state.place(of: $0) }
        }
        state.show(message)
        let mark = markRow(of: message, state: state)
        let timer = CancelID.messageAutoDismiss(message.id)
        // Only a success leaves by itself: a failure waits until it was read.
        guard message.kind == .success else { return .merge(mark, .cancel(id: timer)) }
        let clock = clock
        return .run { [id = message.id] send in
          try await clock.sleep(for: successMessageDuration)
          await send(.dismissMessage(id))
        }
        .cancellable(id: timer, cancelInFlight: true)

      case .dismissMessage(SidebarMessage.failedWorktreesID):
        for message in state.joinedFailures { state.messages.remove(id: message.id) }
        return .none

      case .dismissMessage(let id):
        state.messages.remove(id: id)
        return .cancel(id: CancelID.messageAutoDismiss(id))

      case .messageActionTapped(let id):
        guard let message = state.shownMessages.first(where: { $0.id == id }), let action = message.action
        else { return .none }
        if let reason = state.reasonNotToShow(action) {
          state.messages[id: id]?.detail = [reason, message.detail].compactMap(\.self).joined(separator: "\n")
          state.messages[id: id]?.action = nil
          return .none
        }
        if case .showTab(let worktreeID, let tabID?) = action, !terminalClient.tabExists(worktreeID, tabID) {
          state.messages[id: id]?.detail = ["Its output tab was closed.", message.detail].compactMap(\.self)
            .joined(separator: "\n")
          state.messages[id: id]?.action = .showTab(worktreeID, nil)
          return Self.effect(of: .showTab(worktreeID, nil))
        }
        return .concatenate(.send(.dismissMessage(id)), Self.effect(of: action))

      case .toggleNotificationsPane:
        state.sidebarPane = state.sidebarPane == .notifications ? .worktrees : .notifications
        return .none

      default:
        return .none
      }
    }
  }

  /// Work on the code host goes on while the person is elsewhere. Its row is marked until it is opened or tried again.
  private func markRow(of message: SidebarMessage, state: State) -> Effect<Action> {
    guard let id = message.id.worktreeID, let row = state.sidebarItems[id: id] else { return .none }
    let failure: RowFailure?
    switch message.kind {
    case .progress where row.failure?.work?.running == message.id:
      failure = nil
    case .failure
    where message.action == .showWorktree(id) && id != state.selectedWorktreeID && row.failure?.retry == nil:
      failure = RowFailure(title: message.title, since: now, work: message.id)
    default:
      return .none
    }
    return .send(.sidebarItems(.element(id: id, action: .failureChanged(failure))))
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
    case .archive(let target, _):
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
