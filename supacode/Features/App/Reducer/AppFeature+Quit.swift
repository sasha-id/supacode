import AppKit
import ComposableArchitecture
import Foundation
import SupacodeSettingsFeature
import SupacodeSettingsShared

extension AppFeature {
  /// Quitting and stopping every terminal session, with their questions.
  var quitReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .requestQuit:
        let mode = state.settings.confirmQuitMode
        let needsConfirmation: Bool =
          switch mode {
          case .never: false
          case .always: true
          case .auto: hasActiveWorkBlockingQuit(state: state)
          }
        guard needsConfirmation else {
          return quitEffect(state: &state, terminateSessions: state.settings.terminateSessionsOnQuit)
        }
        return ask(.quit, state: &state)

      case .requestTerminateAllTerminalSessions:
        return ask(.stopAll, state: &state)

      case .quitQuestion(.presented(let answer)):
        state.quitQuestion = nil
        switch answer {
        case .quit: return quitEffect(state: &state, terminateSessions: state.settings.terminateSessionsOnQuit)
        case .quitAndStopAll: return quitEffect(state: &state, terminateSessions: true)
        case .stopAll: return stopAllEffect(state: state)
        }

      default:
        return .none
      }
    }
  }

  /// True when in-flight work would not survive a quit. Steady-state
  /// `.idle` agents are intentionally excluded since persisting them is the
  /// whole reason zmx wraps the shell; only mid-tool-call (`.busy`) and
  /// prompt-waiting (`.awaitingInput`) agents are at risk, also when their
  /// status was marked as read. Running user
  /// scripts also block because their stdout history dies with the shell.
  private func hasActiveWorkBlockingQuit(state: State) -> Bool {
    if terminalClient.hasInflightBlockingScripts() { return true }
    if state.repositories.clones.contains(where: \.isRunning) { return true }
    return state.repositories.sidebarItems.contains { item in
      if item.isUnfinished { return true }
      if !item.runningScripts.isEmpty { return true }
      return item.agentSnapshot.statuses.contains { $0.interrupted != nil }
    }
  }

  private func ask(_ kind: QuitQuestion.Kind, state: inout State) -> Effect<Action> {
    // Cmd-Q again leaves the question he is reading alone.
    if state.quitQuestion?.kind != kind {
      @Dependency(\.zmxClient) var zmxClient
      state.quitQuestion = QuitQuestion(
        kind, in: state, hasScripts: terminalClient.hasInflightBlockingScripts(),
        // Without zmx every terminal is a child of the app.
        endsTerminals: state.settings.terminateSessionsOnQuit || zmxClient.executableURL() == nil)
    }
    // Without the main window the question has nowhere to appear and quitting
    // would wait for an answer to it unseen.
    return .run { @MainActor _ in NSApplication.shared.surfaceMainWindow() }
  }

  /// Closes through the layouts, worktrees not opened since launch included:
  /// each close kills its own session, so the sweep only takes the orphans.
  private func stopAllEffect(state: State) -> Effect<Action> {
    let layouts = state.terminals.layouts
    let closing = Set(layouts.flatMap { $0.layout.allContentIDs.map(\.rawValue) })
    let closes: [Effect<Action>] = layouts.flatMap { layout in
      layout.layout.panes.ids.map { paneID in
        .send(.terminals(.layouts(.element(id: layout.id, action: .closePane(id: paneID)))))
      }
    }
    return .merge(closes + [.run { _ in await terminalClient.reapOrphanSessions(closing) }])
  }

  /// Performs the actual quit. When `terminateSessions` is true we await
  /// `terminateAllSessions` before calling `appLifecycleClient.terminate()`
  /// so the zmx daemon teardown completes inside the process lifetime.
  private func quitEffect(state: inout State, terminateSessions: Bool) -> Effect<Action> {
    let pendingFDEffect = drainPendingResponseFD(state: &state, error: "Supacode is quitting.")
    let pendingAcksEffect = drainAllCommandAcks(state: &state, error: "Supacode is quitting.")
    let terminateEffect: Effect<Action> = .run { @MainActor [terminalClient, appLifecycleClient] _ in
      if terminateSessions {
        await terminalClient.terminateAllSessions()
      }
      appLifecycleClient.terminate()
    }
    return .concatenate(pendingFDEffect, pendingAcksEffect, terminateEffect)
  }
}

extension SidebarItemFeature.State {
  /// Being made, archived or deleted.
  var isUnfinished: Bool { lifecycle.isTerminating || (lifecycle == .pending && !isFailedCreation) }
}
