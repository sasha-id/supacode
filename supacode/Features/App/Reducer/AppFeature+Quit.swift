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
        state.alert = quitConfirmationAlert(
          terminateOnQuit: state.settings.terminateSessionsOnQuit,
          hasBlockingScripts: terminalClient.hasInflightBlockingScripts()
        )
        // Without surfacing the main window, an alert raised from Cmd+Q
        // when no window is up has no scene to anchor to and `terminate()`
        // sits behind an invisible dialog.
        return .run { @MainActor _ in NSApplication.shared.surfaceMainWindow() }

      case .alert(.presented(.confirmQuit)):
        state.alert = nil
        return quitEffect(state: &state, terminateSessions: state.settings.terminateSessionsOnQuit)

      case .alert(.presented(.confirmQuitAndTerminate)):
        state.alert = nil
        return quitEffect(state: &state, terminateSessions: true)

      case .requestTerminateAllTerminalSessions:
        state.alert = AlertState {
          TextState("Terminate All Terminal Sessions?")
        } actions: {
          ButtonState(role: .cancel, action: .dismiss) { TextState("Cancel") }
          ButtonState(role: .destructive, action: .confirmTerminateAllTerminalSessions) {
            TextState("Terminate Sessions")
          }
        } message: {
          TextState(
            "Every terminal tab will be closed and every background shell stopped. "
              + "Running scripts will be lost."
          )
        }
        return .run { @MainActor _ in NSApplication.shared.surfaceMainWindow() }

      case .alert(.presented(.confirmTerminateAllTerminalSessions)):
        state.alert = nil
        // Close through the layouts, worktrees not opened since launch included:
        // each close kills its own session, so the sweep only takes the orphans.
        let layouts = state.terminals.layouts
        let closing = Set(layouts.flatMap { $0.layout.allContentIDs.map(\.rawValue) })
        let closes: [Effect<Action>] = layouts.flatMap { layout in
          layout.layout.panes.ids.map { paneID in
            .send(.terminals(.layouts(.element(id: layout.id, action: .closePane(id: paneID)))))
          }
        }
        return .merge(closes + [.run { _ in await terminalClient.reapOrphanSessions(closing) }])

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
    return state.repositories.sidebarItems.contains { item in
      if item.lifecycle.isTerminating || (item.lifecycle == .pending && !item.isFailedCreation) { return true }
      if !item.runningScripts.isEmpty { return true }
      return item.agentSnapshot.statuses.contains { $0.interrupted != nil }
    }
  }

  /// Single source of truth for the `(terminateOnQuit, hasBlockingScripts)`
  /// matrix that drives the quit alert. Nested for namespacing (single-use).
  struct QuitConfirmationContext: Equatable {
    let terminateOnQuit: Bool
    let hasBlockingScripts: Bool

    var primaryLabel: String {
      switch (terminateOnQuit, hasBlockingScripts) {
      case (false, false): "Quit"
      case (false, true): "Quit and Stop Scripts"
      case (true, false): "Quit and Terminate Sessions"
      case (true, true): "Quit and Stop Everything"
      }
    }

    /// `nil` when the user opted into terminate-on-quit globally; the primary
    /// button already runs the destructive path so a duplicate would be noise.
    var destructiveLabel: String? {
      guard !terminateOnQuit else { return nil }
      return hasBlockingScripts ? "Quit and Stop Everything" : "Quit and Terminate Sessions"
    }

    var message: String {
      switch (terminateOnQuit, hasBlockingScripts) {
      case (false, false):
        return "Terminal sessions keep running in the background after you quit. "
          + "Choose Quit and Terminate Sessions to also close every tab and stop their shells."
      case (false, true):
        return "Running scripts will be stopped and lost. Terminal sessions keep running in the background. "
          + "Choose Quit and Stop Everything to also close every tab and stop their shells."
      case (true, false):
        return "All terminal tabs will be closed and background shells stopped."
      case (true, true):
        return "Running scripts will be stopped and lost. "
          + "All terminal tabs will be closed and background shells stopped."
      }
    }
  }

  /// Builds the quit confirmation. Cancel is the default so a user mashing
  /// Enter never accidentally quits. Labels + message route through
  /// `QuitConfirmationContext` so adding a future axis (e.g. mid-archive)
  /// only edits one matrix instead of three dispatch points.
  private func quitConfirmationAlert(
    terminateOnQuit: Bool,
    hasBlockingScripts: Bool
  ) -> AlertState<Alert> {
    let context = QuitConfirmationContext(
      terminateOnQuit: terminateOnQuit,
      hasBlockingScripts: hasBlockingScripts
    )
    return AlertState {
      TextState("Quit Supacode?")
    } actions: {
      ButtonState(role: .cancel, action: .dismiss) { TextState("Cancel") }
      ButtonState(action: .confirmQuit) { TextState(context.primaryLabel) }
      if let destructive = context.destructiveLabel {
        ButtonState(role: .destructive, action: .confirmQuitAndTerminate) { TextState(destructive) }
      }
    } message: {
      TextState(context.message)
    }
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
