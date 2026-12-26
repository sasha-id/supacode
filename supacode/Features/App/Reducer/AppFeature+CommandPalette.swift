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
      // This reducer runs before the palette's own, so the switcher opens with its rows.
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

      case .commandPalette(.delegate(.toggleWindowMode)):
        return .send(.toggleWindowModeForFocusedPane)

      case .commandPalette(.delegate(.layoutCommand(let command))):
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

      case .commandPalette(.delegate(.openSettings)):
        return .send(.settings(.setSelection(.general)))

      case .commandPalette(.delegate(.newWorktree)):
        return .send(.repositories(.createRandomWorktree))

      case .commandPalette(.delegate(.newWorktreeNamed(let name))):
        @Shared(.settingsFile) var settingsFile
        let settings = settingsFile.global
        if state.repositories.canCreateWorktree, let repository = state.repositories.repositoryForWorktreeCreation {
          guard settings.promptForWorktreeCreation else {
            return .send(
              .repositories(
                .createWorktreeInRepository(
                  repositoryID: repository.id,
                  nameSource: .explicit(name),
                  baseRefSource: .repositorySetting,
                  fetchOrigin: settings.fetchOriginBeforeWorktreeCreation
                )))
          }
          state.commandPalette.requestedBranchName = name
        }
        // Without a repository to create in, this says why.
        return .send(.repositories(.createRandomWorktree))

      case .repositories(.promptedWorktreeCreationDataLoaded):
        guard let name = state.commandPalette.requestedBranchName else { return .none }
        state.commandPalette.requestedBranchName = nil
        // The prompt appears with this very action, so its name follows in the next one.
        return .send(.commandPalette(.delegate(.fillNewWorktreePrompt(name))))

      case .commandPalette(.delegate(.fillNewWorktreePrompt(let name))):
        state.repositories.worktreeCreationPrompt?.branchName = name
        return .none

      case .commandPalette(.delegate(.openRepository)):
        return .send(.repositories(.setOpenPanelPresented(true)))

      case .commandPalette(.delegate(.addRemoteRepository)):
        return .send(.repositories(.requestAddRemoteRepository))

      case .commandPalette(.delegate(.removeWorktree(let worktreeID, let repositoryID))):
        return .send(
          .repositories(
            .requestDeleteSidebarItems([
              RepositoriesFeature.DeleteWorktreeTarget(
                worktreeID: worktreeID, repositoryID: repositoryID)
            ])))

      case .commandPalette(.delegate(.archiveWorktree(let worktreeID, let repositoryID))):
        return .send(.repositories(.requestArchiveWorktree(worktreeID, repositoryID)))

      case .commandPalette(.delegate(.renameBranch(let worktreeID, let repositoryID))):
        return .send(.repositories(.requestRenameBranch(worktreeID, repositoryID)))

      case .commandPalette(.delegate(.customizeRepositoryAppearance(let repositoryID))):
        return .send(.repositories(.requestCustomizeRepository(repositoryID)))

      case .commandPalette(.delegate(.customizeWorktreeAppearance(let worktreeID, let repositoryID))):
        return .send(.repositories(.requestCustomizeWorktree(worktreeID, repositoryID)))

      case .commandPalette(.delegate(.viewArchivedWorktrees)):
        return .send(.repositories(.selectArchivedWorktrees))

      case .commandPalette(.delegate(.refreshWorktrees)):
        return .send(.refreshWorktreesRequested)

      case .commandPalette(.delegate(.ghosttyCommand(let action))):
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

      case .commandPalette(.delegate(.openPullRequest(let worktreeID))):
        return .send(.repositories(.pullRequestAction(worktreeID, .openOnGithub)))

      case .commandPalette(.delegate(.markPullRequestReady(let worktreeID))):
        return .send(.repositories(.pullRequestAction(worktreeID, .markReadyForReview)))

      case .commandPalette(.delegate(.mergePullRequest(let worktreeID))):
        return .send(.repositories(.pullRequestAction(worktreeID, .merge)))

      case .commandPalette(.delegate(.closePullRequest(let worktreeID))):
        return .send(.repositories(.pullRequestAction(worktreeID, .close)))

      case .commandPalette(.delegate(.copyFailingJobURL(let worktreeID))):
        return .send(.repositories(.pullRequestAction(worktreeID, .copyFailingJobURL)))

      case .commandPalette(.delegate(.copyCiFailureLogs(let worktreeID))):
        return .send(.repositories(.pullRequestAction(worktreeID, .copyCiFailureLogs)))

      case .commandPalette(.delegate(.rerunFailedJobs(let worktreeID))):
        return .send(.repositories(.pullRequestAction(worktreeID, .rerunFailedJobs)))

      case .commandPalette(.delegate(.openFailingCheckDetails(let worktreeID))):
        return .send(.repositories(.pullRequestAction(worktreeID, .openFailingCheckDetails)))

      case .commandPalette(.delegate(.runScript(let definition))):
        return .send(.runNamedScript(definition))

      case .commandPalette(.delegate(.stopScript(let scriptID, _))):
        // If a script was removed from settings while still running,
        // it won't appear here. That is intentional — the terminal
        // tab stays open and cleans up on natural completion or when
        // the user closes the tab manually.
        guard let definition = state.allScripts.first(where: { $0.id == scriptID }) else {
          return .none
        }
        return .send(.stopScript(definition))

      #if DEBUG
        case .commandPalette(.delegate(.debugTestMessage(let message))):
          return .send(.repositories(.showMessage(message)))
      #endif

      default:
        return .none
      }
    }
  }
}
