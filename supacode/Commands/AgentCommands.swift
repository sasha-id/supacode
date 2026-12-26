import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI

/// Everything about agents, the jump to the next one first. No counts in the titles: each change of a title makes
/// AppKit rebuild the whole menu bar.
struct AgentCommands: Commands {
  @Bindable var store: StoreOf<AppFeature>
  @FocusedValue(\.toggleNotificationsPaneAction) private var toggleNotificationsPaneAction
  @FocusedValue(\.terminateAllTerminalSessionsAction) private var terminateAllTerminalSessionsAction

  var body: some Commands {
    let snapshot = store.worktreeMenuSnapshot
    let next = AppShortcuts.jumpToLatestUnread.effective(from: snapshot.shortcutOverrides)
    let previous = AppShortcuts.previousAgent.effective(from: snapshot.shortcutOverrides)
    let notifications = AppShortcuts.toggleNotificationsInspector.effective(from: snapshot.shortcutOverrides)
    CommandMenu("Agents") {
      Button("Next Agent That Needs You") { store.send(.jumpToLatestUnread) }
        .appKeyboardShortcut(next)
        .help("Go to the agent that waits longest (\(next?.display ?? "none"))")
        .disabled(!snapshot.canShowNextAgent)
      Button("Previous Agent That Needs You") { store.send(.repositories(.agentStatus(.showPrevious))) }
        .appKeyboardShortcut(previous)
        .help("Go back to the agent before (\(previous?.display ?? "none"))")
        .disabled(!snapshot.canShowNextAgent)
      Divider()
      Button("Show Notifications") { toggleNotificationsPaneAction?() }
        .appKeyboardShortcut(notifications)
        .help("Show or hide the notifications in the sidebar (\(notifications?.display ?? "none"))")
        .disabled(toggleNotificationsPaneAction?.isEnabled != true)
      Button("Mark Finished as Read") { store.send(.repositories(.agentStatus(.markAllFinishedRead))) }
        .help("Mark every finished agent as read")
        .disabled(!snapshot.hasFinishedAgents)
      Divider()
      Button("Stop All Terminals…") { terminateAllTerminalSessionsAction?() }
        .help("End every terminal and what runs in it")
        .disabled(terminateAllTerminalSessionsAction?.isEnabled != true)
    }
  }
}

private struct TerminateAllTerminalSessionsActionKey: FocusedValueKey {
  typealias Value = FocusedAction<Void>
}

extension FocusedValues {
  /// Wired as a scene action so the menu enable state tracks app-wide surface
  /// presence, not the currently-selected worktree.
  var terminateAllTerminalSessionsAction: FocusedAction<Void>? {
    get { self[TerminateAllTerminalSessionsActionKey.self] }
    set { self[TerminateAllTerminalSessionsActionKey.self] = newValue }
  }
}
