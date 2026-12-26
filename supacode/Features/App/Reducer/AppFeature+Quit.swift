import AppKit
import ComposableArchitecture
import Foundation
import SupacodeSettingsFeature
import SupacodeSettingsShared

extension AppFeature {
  struct Quit: Equatable {
    let stopsTerminals: Bool
    /// For the running clones to end.
    var isWaiting = true
  }

  /// Quitting and stopping every terminal session, with their questions.
  var quitReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      // Once it was decided nothing asks or quits a second time.
      case .requestQuit where state.quit != nil, .requestTerminateAllTerminalSessions where state.quit != nil:
        return .none

      case .requestQuit:
        let mode = state.settings.confirmQuitMode
        let needsConfirmation: Bool =
          switch mode {
          case .never: false
          case .always: true
          case .auto: hasActiveWorkBlockingQuit(state: state)
          }
        guard needsConfirmation else {
          return quitEffect(state: &state, stopsTerminals: state.settings.terminateSessionsOnQuit)
        }
        return ask(.quit, state: &state)

      case .requestTerminateAllTerminalSessions:
        return ask(.stopAll, state: &state)

      case .quitQuestion(.presented(let answer)):
        guard let question = state.quitQuestion else { return .none }
        state.quitQuestion = nil
        return accept(answer, to: question, isAlert: false, state: &state)

      case .quitAlertAnswered(let answer):
        guard let question = state.quitAlert else { return .none }
        state.quitAlert = nil
        guard let answer else { return .none }
        return accept(answer, to: question, isAlert: true, state: &state)

      case .repositories(.clone(let id, .cancelled)), .repositories(.clone(let id, .failed)):
        let isLast = !state.repositories.clones.contains { $0.isRunning && $0.id != id }
        return state.quit != nil && isLast ? .send(.quitNow) : .none

      case .quitNow:
        guard let quit = state.quit, quit.isWaiting else { return .none }
        state.quit?.isWaiting = false
        return .run { @MainActor [terminalClient, appLifecycleClient] send in
          // Awaited, so that the teardown completes inside the process lifetime.
          if quit.stopsTerminals { await terminalClient.terminateAllSessions() }
          appLifecycleClient.terminate()
          // Reached only when something held it up.
          send(.quitDidNotHappen)
        }

      case .quitDidNotHappen:
        state.quit = nil
        return .none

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

  private func question(_ kind: QuitQuestion.Kind, state: State) -> QuitQuestion {
    @Dependency(\.zmxClient) var zmxClient
    return QuitQuestion(
      kind, in: state, hasScripts: terminalClient.hasInflightBlockingScripts(),
      hasZmx: zmxClient.executableURL() != nil)
  }

  private func ask(_ kind: QuitQuestion.Kind, state: inout State) -> Effect<Action> {
    // Cmd-Q again leaves the question he is reading alone.
    guard state.quitAlert == nil else { return .none }
    if state.quitQuestion?.kind != kind {
      let isAlert = state.quitQuestion == nil && appLifecycleClient.hasOpenDialog()
      return show(question(kind, state: state), isAlert: isAlert, state: &state)
    }
    return .run { @MainActor _ in NSApplication.shared.surfaceMainWindow() }
  }

  private func show(_ question: QuitQuestion, isAlert: Bool, state: inout State) -> Effect<Action> {
    guard isAlert else {
      state.quitQuestion = question
      // Without the main window the question has nowhere to appear and quitting
      // would wait for an answer to it unseen.
      return .run { @MainActor _ in NSApplication.shared.surfaceMainWindow() }
    }
    state.quitAlert = question
    return .run { [appLifecycleClient] send in
      await send(.quitAlertAnswered(appLifecycleClient.askToQuit(question)))
    }
  }

  private func accept(
    _ answer: QuitQuestion.Answer, to shown: QuitQuestion, isAlert: Bool, state: inout State
  ) -> Effect<Action> {
    var now = question(shown.kind, state: state)
    // Plain Quit stops nothing, unless the question said so.
    guard answer == .quit && !shown.endsTerminals || !now.goesBeyond(shown) else {
      now.hasChanged = true
      return show(now, isAlert: isAlert, state: &state)
    }
    return switch answer {
    case .quit: quitEffect(state: &state, stopsTerminals: false)
    case .quitAndStopAll: quitEffect(state: &state, stopsTerminals: true)
    case .stopAll: stopAllEffect(state: state)
    }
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

  /// Quits once every running clone has ended and cleaned up, or after three seconds.
  private func quitEffect(state: inout State, stopsTerminals: Bool) -> Effect<Action> {
    state.quit = Quit(stopsTerminals: stopsTerminals)
    let pendingFDEffect = drainPendingResponseFD(state: &state, error: "Supacode is quitting.")
    let pendingAcksEffect = drainAllCommandAcks(state: &state, error: "Supacode is quitting.")
    let clones = state.repositories.clones.filter(\.isRunning).map(\.id)
    guard !clones.isEmpty else {
      return .concatenate(pendingFDEffect, pendingAcksEffect, .send(.quitNow))
    }
    return .merge(
      .concatenate(pendingFDEffect, pendingAcksEffect),
      .merge(clones.map { .send(.repositories(.clone($0, .cancelTapped))) }),
      .run { [clock] send in
        try await clock.sleep(for: .seconds(3))
        await send(.quitNow)
      })
  }
}

extension SidebarItemFeature.State {
  /// Being made, archived or deleted.
  var isUnfinished: Bool { lifecycle.isTerminating || (lifecycle == .pending && !isFailedCreation) }
}
