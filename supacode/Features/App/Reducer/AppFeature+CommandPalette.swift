import AppKit
import ComposableArchitecture
import Foundation
import SupacodeSettingsFeature
import SupacodeSettingsShared

extension AppFeature {
  /// Runs what was chosen in the command palette or the worktree switcher.
  var commandPaletteReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      // This reducer runs before the palette's own, so the panel opens with its rows.
      case .commandPalette(.togglePresentInMode(.commands)):
        if !state.commandPalette.isPresented || state.commandPalette.mode != .commands {
          state.commandPalette.commands = CommandPalette(state)
        }
        return .none

      case .commandPalette(.togglePresentInMode(.worktreeSwitcher)):
        if !state.commandPalette.isPresented || state.commandPalette.mode != .worktreeSwitcher {
          state.commandPalette.switcher = WorktreeSwitcher(state.repositories)
        }
        return .none

      case .commandPalette(.delegate(.selectWorktree(let worktreeID))):
        // The switcher keeps its rows while open, so a worktree can be gone by now.
        guard state.repositories.sidebarItems[id: state.repositories.resolvedWorktreeID(for: worktreeID)] != nil else {
          return .send(.commandPalette(.delegate(.dismissedWithoutSelection)))
        }
        // Always-focused-terminal: palette completion lands focus in the
        // chosen worktree's terminal, matching the menu/deeplink paths
        // that already passed focusTerminal: true.
        return .send(.repositories(.selectWorktree(worktreeID, focusTerminal: true)))

      case .commandPalette(.delegate(.dismissedWithoutSelection)):
        // Always-focused-terminal invariant. Cancellation paths (Esc, outside
        // tap, programmatic close) don't carry a destination; refocus the
        // current worktree's terminal so the cursor never lingers nowhere.
        guard let worktreeID = state.repositories.selectedWorktreeID,
          state.repositories.sidebarItems[id: worktreeID] != nil
        else { return .none }
        return .send(
          .repositories(.sidebarItems(.element(id: worktreeID, action: .focusTerminalRequested)))
        )

      // It would act on a worktree the person did not see named.
      case .commandPalette(.delegate(.run(_, seenIn: let worktreeID?)))
      where worktreeID != state.repositories.selectedWorktreeID:
        return .merge(
          .send(
            .repositories(
              .showMessage(.failure("Another worktree is selected now. Nothing was done.")))),
          .send(.commandPalette(.delegate(.dismissedWithoutSelection)))
        )

      case .commandPalette(.delegate(.run(.toggleWindowMode, seenIn: _))):
        return .send(.toggleWindowModeForFocusedPane)

      case .commandPalette(.delegate(.run(.layoutCommand(let command), seenIn: _))):
        switch command {
        case .newTerminalTab:
          return .send(.newTerminal)
        case .closeTab:
          return .send(.closeTab)
        case .splitRight:
          return .send(.splitTerminal(.right))
        case .splitLeft:
          return .send(.splitTerminal(.left))
        case .splitDown:
          return .send(.splitTerminal(.down))
        case .splitUp:
          return .send(.splitTerminal(.up))
        case .focusSplitRight:
          return .send(.focusSplit(.right))
        case .focusSplitLeft:
          return .send(.focusSplit(.left))
        case .focusSplitDown:
          return .send(.focusSplit(.down))
        case .focusSplitUp:
          return .send(.focusSplit(.up))
        case .toggleSplitZoom:
          return .send(.toggleSplitZoom)
        case .equalizeSplits:
          return .send(.equalizeSplits)
        }

      case .commandPalette(.delegate(.run(.goToWorktree, seenIn: _))):
        return .send(.commandPalette(.togglePresentInMode(.worktreeSwitcher)))

      case .commandPalette(.delegate(.run(.showNotifications, seenIn: _))):
        state.commandPalette.notificationsRequests += 1
        return .none

      case .commandPalette(.delegate(.run(.nextAgent, seenIn: _))):
        return .send(.jumpToLatestUnread)

      case .commandPalette(.delegate(.run(.openWorktree(let editor), seenIn: _))):
        return .send(.openWorktree(editor))

      case .commandPalette(.delegate(.run(.revealInFinder, seenIn: _))):
        return .send(.revealInFinder)

      case .commandPalette(.delegate(.run(.toggleFiles, seenIn: _))):
        return .send(.repositories(.toggleInspectorPane(.files)))

      case .commandPalette(.delegate(.run(.openSettings, seenIn: _))):
        return openSettings(.general, state: &state)

      case .commandPalette(.delegate(.run(.openSettingsPage(let page), seenIn: _))):
        return openSettings(page, state: &state)

      case .commandPalette(.delegate(.run(.newWorktree, seenIn: _))):
        return .send(.repositories(.createRandomWorktree))

      case .commandPalette(.delegate(.newWorktreeNamed(let name))):
        guard let repository = state.repositories.repositoryForWorktreeCreation else {
          // Says why there is none to create in.
          return .send(.repositories(.createRandomWorktree))
        }
        return .send(.repositories(.createRandomWorktreeInRepository(repository.id, branchName: name)))

      case .commandPalette(.delegate(.run(.openRepository, seenIn: _))):
        return .send(.repositories(.setOpenPanelPresented(true)))

      case .commandPalette(.delegate(.run(.addRemoteRepository, seenIn: _))):
        return .send(.repositories(.requestAddRemoteRepository))

      case .commandPalette(.delegate(.run(.archiveWorktree(let worktreeID, let repositoryID), seenIn: _))):
        return .send(.repositories(.requestArchiveWorktree(worktreeID, repositoryID)))

      case .commandPalette(.delegate(.run(.renameBranch(let worktreeID, let repositoryID), seenIn: _))):
        return .send(.repositories(.requestRenameBranch(worktreeID, repositoryID)))

      case .commandPalette(.delegate(.run(.customizeRepositoryAppearance(let repositoryID), seenIn: _))):
        return .send(.repositories(.beginRename(.repository(repositoryID))))

      case .commandPalette(.delegate(.run(.customizeWorktreeAppearance(let worktreeID, let repositoryID), seenIn: _))):
        return .send(.repositories(.beginRename(.worktree(worktreeID, repositoryID))))

      case .commandPalette(.delegate(.run(.viewArchivedWorktrees, seenIn: _))):
        return .send(.repositories(.selectArchivedWorktrees))

      case .commandPalette(.delegate(.run(.refreshWorktrees, seenIn: _))):
        return .send(.refreshWorktreesRequested)

      case .commandPalette(.delegate(.run(.ghosttyCommand(let action), seenIn: _))):
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID) else {
          return .none
        }
        // Ghostty void actions emit bare tag names; no colon.
        let command: TerminalClient.Command
        if action == "prompt_surface_title" || action == "prompt_tab_title" {
          // Capture the focused tab synchronously so a fast tab switch between dispatch
          // and effect execution can't redirect the rename to the wrong tab.
          let tabID = terminalClient.selectedTabID(worktree.id)
          command = .beginTabRename(worktree, tabID: tabID)
        } else if let surfaceID = terminalClient.selectedSurfaceID(worktree.id) {
          command = .performBindingActionOnSurface(worktree, surfaceID: surfaceID, action: action)
        } else {
          command = .performBindingAction(worktree, action: action)
        }
        return .run { _ in
          await terminalClient.send(command)
        }

      case .commandPalette(.delegate(.run(.openPullRequest, seenIn: _))):
        return .send(.repositories(.openSelectedWorktreePullRequest))

      // Merging and closing open their question here; nothing in the palette does either.
      case .commandPalette(.delegate(.run(.pullRequest(let worktreeID, let action), seenIn: _))):
        return .send(.repositories(.pullRequestAction(worktreeID, action)))

      case .commandPalette(.delegate(.run(.runScript(let definition), seenIn: _))):
        return .send(.runNamedScript(definition))

      case .commandPalette(.delegate(.run(.stopScript(let scriptID), seenIn: _))):
        // If a script was removed from settings while still running,
        // it won't appear here. That is intentional — the terminal
        // tab stays open and cleans up on natural completion or when
        // the user closes the tab manually.
        guard let definition = state.allScripts.first(where: { $0.id == scriptID }) else {
          return .none
        }
        return .send(.stopScript(definition.id))

      #if DEBUG
        case .commandPalette(.delegate(.run(.debugTestMessage(let message), seenIn: _))):
          return .send(.repositories(.showMessage(message)))
      #endif

      default:
        return .none
      }
    }
  }

  /// Selecting a page opens the window, but only when the selection changes.
  private func openSettings(_ page: SettingsSection, state: inout State) -> Effect<Action> {
    if state.settings.selection == page { state.commandPalette.settingsRequests += 1 }
    return .send(.settings(.setSelection(page)))
  }
}
