import AppKit
import ComposableArchitecture
import Foundation
import OrderedCollections
import SupacodeSettingsFeature
import SupacodeSettingsShared

private nonisolated let deeplinkLogger = SupaLogger("Deeplink")
private nonisolated let notificationsLogger = SupaLogger("Notifications")

extension AppFeature {
  /// Links and command-line requests, their questions and their late answers.
  var deeplinkReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .deeplinkReceived(let url, let source, let responseFD):
        let deeplinkClient = deeplinkClient
        guard let parsed = deeplinkClient.parse(url) else {
          deeplinkLogger.warning("Failed to parse deeplink URL: \(url)")
          // Close the socket FD with an error so the CLI doesn't hang.
          if let responseFD {
            return sendSocketResponse(
              clientFD: responseFD, ok: false, error: "Invalid deeplink: \(url.absoluteString)")
          }
          if url.scheme == "supacode" {
            state.alert = AlertState {
              TextState("Invalid deeplink")
            } actions: {
              ButtonState(role: .cancel, action: .dismiss) {
                TextState("OK")
              }
            } message: {
              TextState("The deeplink URL could not be recognized: \(url.absoluteString)")
            }
          }
          return .none
        }
        guard state.repositories.isInitialLoadComplete else {
          // Socket commands arriving before load is complete get an immediate error
          // since pendingDeeplinks stores parsed Deeplink values without the socket
          // FD, and replaying them later would leave the CLI client hanging.
          if let responseFD {
            return sendSocketResponse(
              clientFD: responseFD, ok: false, error: "Supacode is still loading. Try again.")
          }
          state.pendingDeeplinks.append(parsed)
          return .none
        }
        let timeoutSeconds = Self.parseTimeoutSeconds(from: url)
        return .send(
          .deeplink(parsed, source: source, responseFD: responseFD, timeoutSeconds: timeoutSeconds))

      case .deeplink(let deeplink, let source, let responseFD, let timeoutSeconds):
        let command = isolateSocketCommandAlert(responseFD: responseFD, state: &state) { state in
          handleDeeplink(
            deeplink, source: source, responseFD: responseFD,
            timeoutSeconds: timeoutSeconds, state: &state)
        }
        guard let responseFD else { return command.effect }
        // This command opened a dialog; it answers this fd when the dialog resolves.
        // A dialog belonging to another fd must not strand this one.
        guard state.deeplinkInputConfirmation?.responseFD != responseFD else { return command.effect }
        // A completion-based ack was registered; it resolves when the operation finishes.
        guard state.pendingCommandAcks[id: responseFD] == nil else { return command.effect }
        return .concatenate(
          command.effect,
          sendSocketResponse(
            clientFD: responseFD, ok: command.error == nil, error: command.error))

      case .commandAckTimedOut(let responseFD, let token):
        // Ignore a stale watchdog whose ack was already resolved (and whose fd
        // may have been recycled by a newer ack with a different token).
        guard let ack = state.pendingCommandAcks[id: responseFD], ack.token == token else {
          return .none
        }
        state.pendingCommandAcks.remove(id: responseFD)
        // Nobody waits for the answer to its question any more; one already given counts.
        let question = state.repositories.deletionQuestion
        let isAsking = question?.origin?.ackToken == token && question?.isConfirming == false
        let isAskingToRemove = state.repositories.removalQuestion?.origin?.ackToken == token
        return .merge(
          isAsking ? .send(.repositories(.deletionQuestion(.dismiss))) : .none,
          isAskingToRemove ? .send(.repositories(.removalQuestion(.dismiss))) : .none,
          sendSocketResponse(
            clientFD: ack.responseFD, ok: false,
            error: "Timed out waiting for the operation to complete."))

      case .deeplinkConfirmationTimedOut(let responseFD, let token):
        // Ignore a stale watchdog whose dialog was already resolved (and whose fd
        // may have been recycled by a newer dialog with a different token).
        guard let confirmation = state.deeplinkInputConfirmation,
          confirmation.responseFD == responseFD, confirmation.timeoutToken == token
        else { return .none }
        state.deeplinkInputConfirmation = nil
        return sendSocketResponse(
          clientFD: responseFD, ok: false, error: "Timed out waiting for confirmation.")

      case .deeplinkReferenceOpened:
        state.isDeeplinkReferenceRequested = false
        return .none

      case .deeplinkInputConfirmation(.presented(.delegate(.confirm))):
        guard let shown = state.deeplinkInputConfirmation else { return .none }
        // What runs or stops can have changed under the open question.
        if let now = deeplinkQuestion(for: shown.link, state: state), now.goesBeyond(shown.question) {
          state.deeplinkInputConfirmation?.question = now
          state.deeplinkInputConfirmation?.hasChanged = true
          return .none
        }
        let pendingFD = shown.responseFD
        state.deeplinkInputConfirmation = nil
        let command = isolateSocketCommandAlert(responseFD: pendingFD, state: &state) { state in
          guard case .worktree(let worktreeID, let action, let background) = shown.link else {
            return handleDeeplink(shown.link, state: &state, isConfirmed: true)
          }
          // The initial deeplink dispatch already ran the select (or deliberately
          // skipped it when backgrounded). Re-dispatch only the action effect.
          return worktreeActionEffect(
            worktreeID: worktreeID,
            action: action,
            state: &state,
            bypassConfirmation: true,
            responseFD: pendingFD,
            timeoutSeconds: shown.timeoutSeconds,
            background: background,
          )
        }
        let responseEffect: Effect<Action>
        if let pendingFD, state.pendingCommandAcks[id: pendingFD] != nil {
          // Completion-based ack registered; it resolves when the operation finishes.
          responseEffect = .none
        } else if let pendingFD {
          responseEffect = sendSocketResponse(
            clientFD: pendingFD,
            ok: command.error == nil,
            error: command.error)
        } else {
          responseEffect = .none
        }
        return .concatenate(
          .cancel(id: CancelID.deeplinkConfirmationTimeout),
          command.effect, responseEffect)

      case .deeplinkInputConfirmation(.presented(.delegate(.openLinkSettings))):
        return .send(.settings(.setSelection(.developer)))

      case .deeplinkInputConfirmation(.presented(.delegate(.cancel))):
        let pendingFD = state.deeplinkInputConfirmation?.responseFD
        state.deeplinkInputConfirmation = nil
        let cancelWatchdog: Effect<Action> = .cancel(id: CancelID.deeplinkConfirmationTimeout)
        guard let clientFD = pendingFD else { return cancelWatchdog }
        return .merge(
          cancelWatchdog,
          sendSocketResponse(clientFD: clientFD, ok: false, error: "Cancelled by user."))

      case .deeplinkInputConfirmation(.dismiss):
        // Drain any pending responseFD when TCA auto-dismisses the dialog
        // so the CLI client does not hang.
        return .merge(
          .cancel(id: CancelID.deeplinkConfirmationTimeout),
          drainPendingResponseFD(state: &state, error: "Dialog dismissed."))

      case .deeplinkInputConfirmation:
        return .none

      default:
        return .none
      }
    }
  }

  // MARK: - Deeplink handling.

  // MARK: Deeplink dispatch.

  private func handleDeeplink(
    _ deeplink: Deeplink,
    source: ActionSource = .urlScheme,
    responseFD: Int32? = nil,
    timeoutSeconds: Int = defaultCommandTimeoutSeconds,
    state: inout State,
    isConfirmed: Bool = false
  ) -> Effect<Action> {
    // Commands from the terminal open and create without a question; a link never does.
    let asks = source == .urlScheme && !isConfirmed
    switch deeplink {
    case .open:
      return .run { @MainActor _ in NSApplication.shared.surfaceMainWindow() }
    case .help:
      state.isDeeplinkReferenceRequested = true
      return .none
    case .worktree(let worktreeID, let action, let background):
      return handleWorktreeDeeplink(
        worktreeID: worktreeID, action: action, source: source, responseFD: responseFD,
        timeoutSeconds: timeoutSeconds, state: &state, background: background
      )
    case .repoOpen(let path):
      if asks { return presentLinkQuestion(deeplink, state: &state) }
      return .send(.repositories(.openRepositories([path])))
    case .repoWorktreeNew(
      let repositoryID,
      let branch,
      let baseRef,
      let upstream,
      let fetchOrigin,
      let worktreeName,
      let worktreePath,
      let background,
      let pin,
      let reuseExistingBranch
    ):
      return handleRepoWorktreeNewDeeplink(
        repositoryID: repositoryID, branch: branch, baseRef: baseRef,
        upstream: WorktreeUpstreamPreference(deeplinkValue: upstream), fetchOrigin: fetchOrigin,
        worktreeName: worktreeName, worktreePath: worktreePath,
        responseFD: responseFD, timeoutSeconds: timeoutSeconds, state: &state,
        background: background, pin: pin, reuseExistingBranch: reuseExistingBranch, linkToAsk: asks ? deeplink : nil)
    case .settings(let section):
      return handleSettingsDeeplink(section: section)
    case .settingsRepo(let repositoryID):
      guard let repository = state.repositories.repositories[id: repositoryID] else {
        deeplinkLogger.warning("Repository not found for settings deeplink: \(repositoryID)")
        state.alert = repositoryNotFoundAlert()
        return .none
      }
      // Folders have no general settings pane — send them to the
      // scripts page (the only settings surface that applies).
      let section: SettingsSection =
        repository.isGitRepository ? .repository(repositoryID.rawValue) : .repositoryScripts(repositoryID.rawValue)
      return .send(.settings(.setSelection(section)))
    case .settingsRepoScripts(let repositoryID):
      guard state.repositories.repositories[id: repositoryID] != nil else {
        deeplinkLogger.warning("Repository not found for settings repo scripts deeplink: \(repositoryID)")
        state.alert = repositoryNotFoundAlert()
        return .none
      }
      return .send(.settings(.setSelection(.repositoryScripts(repositoryID.rawValue))))
    }
  }

  // MARK: Worktree-new deeplink dispatch.

  private func handleRepoWorktreeNewDeeplink(
    repositoryID: Repository.ID,
    branch: String? = nil,
    baseRef: String? = nil,
    upstream: WorktreeUpstreamPreference = .automatic,
    fetchOrigin: Bool = false,
    worktreeName: String? = nil,
    worktreePath: String? = nil,
    responseFD: Int32? = nil,
    timeoutSeconds: Int = defaultCommandTimeoutSeconds,
    state: inout State,
    background: Bool = false,
    pin: Bool = false,
    reuseExistingBranch: Bool = false,
    linkToAsk: Deeplink? = nil
  ) -> Effect<Action> {
    guard let repository = state.repositories.repositories[id: repositoryID] else {
      deeplinkLogger.warning("Repository not found: \(repositoryID)")
      state.alert = repositoryNotFoundAlert()
      return .none
    }
    // Worktree creation is git-only. Reject a folder target with a clear alert
    // rather than letting the request fall into `createWorktreeStream`.
    guard repository.isGitRepository else {
      deeplinkLogger.warning(
        "Ignoring repoWorktreeNew deeplink for folder repository: \(repositoryID)"
      )
      state.alert = AlertState {
        TextState("Worktrees not available")
      } actions: {
        ButtonState(role: .cancel, action: .dismiss) { TextState("OK") }
      } message: {
        TextState("Worktrees are only supported for git repositories.")
      }
      return .none
    }
    if state.repositories.removingRepositoryIDs[repositoryID] != nil {
      state.alert = AlertState {
        TextState("Worktree unavailable")
      } actions: {
        ButtonState(role: .cancel, action: .dismiss) { TextState("OK") }
      } message: {
        TextState("This repository is being removed.")
      }
      return .none
    }
    if reuseExistingBranch {
      guard repository.host == nil else {
        state.alert = scriptAlert(
          title: "Unable to reuse branch",
          message: "An existing branch can be reused only in a local repository."
        )
        return .none
      }
      guard let branch, !branch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        state.alert = scriptAlert(title: "Branch name required", message: "Enter the name of an existing local branch.")
        return .none
      }
    }
    if let linkToAsk {
      @Shared(.settingsFile) var settingsFile
      guard branch == nil, settingsFile.global.promptForWorktreeCreation else {
        return presentLinkQuestion(linkToAsk, state: &state)
      }
      // The New Worktree sheet is the question itself.
      if waitsAsLink(linkToAsk, responseFD: nil, state: &state) { return .none }
      state.isOpeningQuestion = true
      return .send(
        .repositories(
          .createRandomWorktreeInRepository(
            repositoryID, upstream: upstream, background: background, pin: pin,
            linkQuestion: deeplinkQuestion(for: linkToAsk, state: state))))
    }
    // Remote creation bypasses the local pending / first-tab flow (git worktree
    // add over ssh + reload), so it has no completion signal yet and acks
    // immediately. Follow-up: give the remote create + reload its own signal.
    let isRemote = repository.host != nil
    // Correlate the CLI ack through to the new worktree's first tab via a pending
    // id stamped with the monotonic generation so concurrent creations can't
    // collide. Every local path (explicit branch, random name, the interactive
    // prompt) resolves on the first tab and returns the id.
    let pendingID: Worktree.ID?
    if !isRemote, responseFD != nil {
      state.commandAckGeneration += 1
      pendingID = WorktreeID(Self.cliPendingWorktreePrefix + "\(state.commandAckGeneration)")
    } else {
      pendingID = nil
    }
    let completionMatch: CompletionMatch? = pendingID.map {
      .worktreeNew(pendingID: $0, worktreeID: nil)
    }
    guard let branch else {
      return awaitingCompletion(
        .send(
          .repositories(
            .createRandomWorktreeInRepository(
              repositoryID, upstream: upstream, pendingID: pendingID, background: background, pin: pin
            )
          )
        ),
        match: completionMatch,
        responseFD: responseFD, timeoutSeconds: timeoutSeconds, state: &state)
    }
    let placement = WorktreePlacementOverride(
      name: worktreeName?.isEmpty == true ? nil : worktreeName,
      path: worktreePath?.isEmpty == true ? nil : worktreePath
    )
    return awaitingCompletion(
      .send(
        .repositories(
          .createWorktreeInRepository(
            repositoryID: repositoryID,
            nameSource: .explicit(branch),
            baseRefSource: baseRef.map { .explicit($0) } ?? .repositorySetting,
            upstream: upstream,
            fetchOrigin: fetchOrigin,
            placement: placement,
            reuseExistingBranch: reuseExistingBranch,
            pendingID: pendingID,
            background: background,
            pin: pin,
          )
        )
      ),
      match: completionMatch,
      responseFD: responseFD, timeoutSeconds: timeoutSeconds, state: &state)
  }

  // MARK: Worktree deeplink dispatch.

  private func handleWorktreeDeeplink(
    worktreeID rawWorktreeID: Worktree.ID,
    action: Deeplink.WorktreeAction,
    source: ActionSource = .urlScheme,
    responseFD: Int32? = nil,
    timeoutSeconds: Int = defaultCommandTimeoutSeconds,
    state: inout State,
    bypassConfirmation: Bool = false,
    background: Bool = false
  ) -> Effect<Action> {
    let worktreeID = resolveWorktreeID(rawWorktreeID, state: state)
    // A still-creating row supports the pin toggle; every other action needs
    // the real worktree.
    let isPendingPinToggle =
      (action == .pin || action == .unpin)
      && state.repositories.pendingWorktree(for: worktreeID) != nil
    guard state.repositories.worktree(for: worktreeID) != nil || isPendingPinToggle else {
      deeplinkLogger.warning("Worktree not found: \(rawWorktreeID)")
      state.alert = worktreeNotFoundAlert()
      return .none
    }
    // Folders expose the worktree deeplink surface only for the
    // actions that actually apply. `.archive` / `.unarchive` still
    // make no sense for a folder's synthetic main worktree; pin and
    // unpin now flow through the shared bucket machinery.
    if let folderRepoID = state.repositories.repositoryID(for: worktreeID),
      let folderRepo = state.repositories.repositories[id: folderRepoID],
      !folderRepo.isGitRepository
    {
      let incompatibleAction: RepositoriesFeature.FolderIncompatibleAction?
      switch action {
      case .archive: incompatibleAction = .archive
      case .unarchive: incompatibleAction = .unarchive
      default: incompatibleAction = nil
      }
      if let incompatibleAction {
        // Copy shared with the in-reducer folder hotkey handlers
        // via `FolderIncompatibleAction.alertCopy`. The
        // `AlertState<_>` type diverges (this feature's `Alert`
        // has its own action surface) so the struct itself can't
        // be shared, but the title / message strings live in one
        // place and can't drift between entry points.
        let copy = incompatibleAction.alertCopy
        state.alert = AlertState {
          TextState(copy.title)
        } actions: {
          ButtonState(role: .cancel, action: .dismiss) {
            TextState("OK")
          }
        } message: {
          TextState(copy.message)
        }
        return .none
      }
    }

    // These never ask when a command sends them, whatever the setting says. A link always asks.
    let isPlainCommand =
      switch action {
      case .run, .stop, .stopScript: source == .socket
      default: false
      }
    let policyBypass = isPlainCommand || state.settings.automatedActionPolicy.allowsBypass(from: source)
    let waitingLinks = state.waitingLinks
    // Appearance and tab rename are metadata-only updates; don't steal focus for a title change.
    let selectEffect: Effect<Action> =
      action.selectsWorktree && !background
      ? .send(.repositories(.selectWorktree(worktreeID, focusTerminal: true)))
      : .none
    let actionEffect = worktreeActionEffect(
      worktreeID: worktreeID,
      action: action,
      state: &state,
      bypassConfirmation: bypassConfirmation || policyBypass,
      responseFD: responseFD,
      timeoutSeconds: timeoutSeconds,
      background: background,
    )
    // A link that waits moves nothing behind the open question.
    guard state.waitingLinks == waitingLinks else { return actionEffect }
    return .concatenate(selectEffect, actionEffect)
  }

  // swiftlint:disable:next cyclomatic_complexity function_body_length
  private func worktreeActionEffect(
    worktreeID: Worktree.ID,
    action: Deeplink.WorktreeAction,
    state: inout State,
    bypassConfirmation: Bool,
    responseFD: Int32? = nil,
    timeoutSeconds: Int = defaultCommandTimeoutSeconds,
    background: Bool = false
  ) -> Effect<Action> {
    // Block only the actions that would spawn a shell/script at the
    // missing working dir. Cleanup actions (delete/archive/pin) and
    // management of already-spawned terminals stay reachable so the
    // user can actually clear the orphan.
    let spawnsShell: Bool
    switch action {
    case .run, .runScript, .tabNew, .tabSend, .surfaceSplit, .paneSplit:
      spawnsShell = true
    case .surface(_, _, let input):
      spawnsShell = input?.isEmpty == false
    case .select, .stop, .stopScript, .tab, .tabRename, .tabDestroy, .surfaceDestroy,
      .archive, .unarchive, .delete, .pin, .unpin, .appearance,
      .tabMove, .paneFocus, .paneFocusDirection, .paneDestroy, .paneZoom, .paneWindow, .paneEqualize:
      spawnsShell = false
    }
    if spawnsShell, let worktree = state.repositories.worktree(for: worktreeID), worktree.isMissing {
      deeplinkLogger.info(
        "Ignoring shell-spawning deeplink action on missing worktree \(worktreeID)"
      )
      // Set alert so the CLI socket response surfaces a real error instead of silent ok=true.
      state.alert = AlertState {
        TextState("Working directory missing")
      } actions: {
        ButtonState(role: .cancel, action: .dismiss) {
          TextState("OK")
        }
      } message: {
        TextState(
          "\(worktree.name) has no working directory on disk. Restore it or delete the worktree."
        )
      }
      return .none
    }
    switch action {
    case .select:
      return .none
    case .run:
      // Resolve against the target worktree rather than the selection: a background
      // dispatch never selects, and `.runScript` reads the selected worktree.
      guard let worktree = state.repositories.worktree(for: worktreeID) else {
        state.alert = worktreeNotFoundAlert()
        return .none
      }
      guard let definition = mergedScripts(in: worktree).primaryScript else {
        // A foreground call on the selected worktree opens the pane where the missing
        // script would be configured. Anything else alerts: opening a window
        // interrupts more than a focus move. Never `.runScript`: it runs the script
        // as it was when the terminal opened, and asks nothing.
        if !background, worktreeID == state.repositories.selectedWorktreeID,
          let repositoryID = state.repositories.repositoryID(containing: worktreeID)
        {
          return .send(.settings(.setSelection(.repositoryScripts(repositoryID.rawValue))))
        }
        state.alert = scriptAlert(
          title: "No run script",
          message: "\(worktree.name) has no run script configured. Add one in Settings first."
        )
        return .none
      }
      return runScriptDeeplinkEffect(
        worktreeID: worktreeID,
        scriptID: definition.id,
        state: &state,
        bypassConfirmation: bypassConfirmation,
        responseFD: responseFD,
        timeoutSeconds: timeoutSeconds,
        background: background
      )
    case .stop:
      guard bypassConfirmation else {
        return presentDeeplinkConfirmation(
          worktreeID: worktreeID, action: action, state: &state, background: background)
      }
      return sendTerminalCommand(worktreeID: worktreeID, state: &state) { worktree in
        .stopRunScript(worktree, focusing: !background)
      }
    case .runScript(let scriptID):
      return runScriptDeeplinkEffect(
        worktreeID: worktreeID,
        scriptID: scriptID,
        state: &state,
        bypassConfirmation: bypassConfirmation,
        responseFD: responseFD,
        timeoutSeconds: timeoutSeconds,
        background: background
      )
    case .stopScript(let scriptID):
      return stopScriptDeeplinkEffect(
        worktreeID: worktreeID, scriptID: scriptID, state: &state, bypassConfirmation: bypassConfirmation,
        background: background)
    case .archive:
      return deeplinkArchiveWorktreeEffect(
        worktreeID: worktreeID,
        action: action,
        state: &state,
        bypassConfirmation: bypassConfirmation,
        responseFD: responseFD,
        timeoutSeconds: timeoutSeconds,
        background: background
      )
    case .unarchive:
      return .send(.repositories(.unarchiveWorktree(worktreeID)))
    case .delete:
      return deeplinkDeleteWorktreeEffect(
        worktreeID: worktreeID,
        action: action,
        state: &state,
        bypassConfirmation: bypassConfirmation,
        responseFD: responseFD,
        timeoutSeconds: timeoutSeconds,
        background: background
      )
    case .pin:
      return .send(.repositories(.pinWorktree(worktreeID)))
    case .unpin:
      return .send(.repositories(.unpinWorktree(worktreeID)))
    case .appearance(let title, let colorValue):
      guard title != nil || colorValue != nil else {
        // Unreachable: the parser guarantees at least one field.
        // Log so contract drift can't silently ack ok=true.
        deeplinkLogger.warning("Appearance deeplink resolved with neither title nor color")
        return .none
      }
      guard let repositoryID = resolveRepositoryID(for: worktreeID, label: "appearance", state: &state) else {
        return .none
      }
      let stored = storedWorktreeAppearance(worktreeID: worktreeID, repositoryID: repositoryID, state: state)
      let resolvedTitle = title.map(Self.normalizedWorktreeTitle) ?? stored.title
      var resolvedColor = stored.color
      var rejectedColor: String?
      if let colorValue {
        if colorValue.lowercased() == "none" {
          resolvedColor = nil
        } else if let color = RepositoryColor.parse(colorValue) {
          resolvedColor = color
        } else {
          rejectedColor = colorValue
        }
      }
      if let rejectedColor {
        deeplinkLogger.warning("Unrecognized worktree appearance color value: \(rejectedColor)")
        // Alert doubles as the socket-ack failure signal, so the CLI gets ok=false.
        state.alert = AlertState {
          TextState("Invalid color value")
        } actions: {
          ButtonState(role: .cancel, action: .dismiss) {
            TextState("OK")
          }
        } message: {
          TextState(
            "\(rejectedColor) is not a recognized color. Use red, orange, yellow, green, teal, blue, purple, "
              + "#RRGGBB[AA] hex, or none. The tint was left unchanged."
          )
        }
        // Nothing valid to apply when only an invalid color was supplied; a valid title still lands.
        guard title != nil else { return .none }
      }
      return .send(
        .repositories(
          .setWorktreeAppearance(
            worktreeID,
            repositoryID,
            title: resolvedTitle,
            color: resolvedColor
          )
        )
      )
    case .tab(let tabID):
      guard validateTab(worktreeID: worktreeID, tabID: tabID, state: &state) else { return .none }
      return sendTerminalCommand(worktreeID: worktreeID, state: &state) { worktree in
        .selectTab(worktree, tabID: TabID(rawValue: tabID))
      }
    case .tabNew(let input, let id, let title, let pane):
      // A new tab has no override to clear, so a blank title would be dropped silently.
      if let title, TabItem.normalizedCustomTitle(title) == nil {
        deeplinkLogger.warning("Rejecting blank tab title in worktree \(worktreeID)")
        state.alert = blankTabTitleAlert(
          message: "The tab title is blank. Omit the title to keep the terminal title.")
        return .none
      }
      // A pane anchor that resolves nothing must fail loudly, not fall back
      // to a pane the caller didn't ask for. The anchor is a pane token, so it
      // resolves a pane, tab, or content id (matching `createTabAsync`).
      if let pane, !terminalClient.paneExists(worktreeID, pane) {
        deeplinkLogger.warning("Rejecting unknown pane anchor \(pane) in worktree \(worktreeID)")
        state.alert = AlertState {
          TextState("Pane not found")
        } actions: {
          ButtonState(role: .cancel, action: .dismiss) { TextState("OK") }
        } message: {
          TextState("No pane, tab, or content \(pane.uuidString) exists in this worktree to anchor the new tab.")
        }
        return .none
      }
      // Reject explicit IDs colliding with a tab or content id in any worktree
      // (the runtime and hibernation key globally), or an in-flight creation, so
      // a duplicate id can't have one creation resolve the other's ack.
      if let id,
        terminalClient.tabExists(worktreeID, TabID(rawValue: id))
          || terminalClient.idExistsAnywhere(id)
          || Self.hasPendingCreationAck(id: id, state: state)
      {
        state.alert = AlertState {
          TextState("Tab ID already exists")
        } actions: {
          ButtonState(role: .cancel, action: .dismiss) { TextState("OK") }
        } message: {
          TextState("A tab with ID \(id.uuidString) already exists.")
        }
        return .none
      }
      guard let input, !input.isEmpty else {
        // Only a new worktree has its setup script still to run. In an older one a link would start it unasked.
        let isNew = state.repositories.sidebarItems[id: worktreeID]?.lifecycle == .pending
        let effect = sendTerminalCommand(worktreeID: worktreeID, state: &state) { worktree in
          .createTab(
            worktree, runSetupScriptIfNew: isNew, id: id, title: title, focusing: !background,
            anchor: pane)
        }
        return awaitingCompletion(
          effect, match: id.map { .tabInWorktree(worktreeID: worktreeID, tabID: $0) },
          responseFD: responseFD, timeoutSeconds: timeoutSeconds, state: &state)
      }
      if requiresInputConfirmation(state: state, bypassConfirmation: bypassConfirmation) {
        return presentDeeplinkConfirmation(
          worktreeID: worktreeID, responseFD: responseFD, timeoutSeconds: timeoutSeconds,
          action: action, state: &state, background: background)
      }
      let effect = sendTerminalCommand(worktreeID: worktreeID, state: &state) { worktree in
        .createTabWithInput(
          worktree,
          input: input,
          runSetupScriptIfNew: false,
          id: id,
          title: title,
          focusing: !background,
          anchor: pane
        )
      }
      return awaitingCompletion(
        effect, match: id.map { .tabInWorktree(worktreeID: worktreeID, tabID: $0) },
        responseFD: responseFD, timeoutSeconds: timeoutSeconds, state: &state)
    case .tabRename(let tabID, let title):
      guard validateTab(worktreeID: worktreeID, tabID: tabID, state: &state) else { return .none }
      // A blank title clears the override, but one that survives only as control
      // characters would wipe it while reporting the rename as applied.
      let clearsTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      if !clearsTitle, TabItem.normalizedCustomTitle(title) == nil {
        deeplinkLogger.warning("Rejecting unrenderable tab title in worktree \(worktreeID)")
        state.alert = blankTabTitleAlert(
          message: "The tab title has no visible characters. Pass an empty title to clear it.")
        return .none
      }
      guard terminalClient.tabCanRename(worktreeID, TabID(rawValue: tabID)) else {
        deeplinkLogger.warning("Tab \(tabID) has a locked title in worktree \(worktreeID)")
        state.alert = AlertState {
          TextState("Tab cannot be renamed")
        } actions: {
          ButtonState(role: .cancel, action: .dismiss) {
            TextState("OK")
          }
        } message: {
          TextState("This tab's title is locked and cannot be changed.")
        }
        return .none
      }
      let effect = sendTerminalCommand(worktreeID: worktreeID, state: &state) { worktree in
        .renameTab(worktree, tabID: TabID(rawValue: tabID), title: title)
      }
      return awaitingCompletion(
        effect, match: .tabRenamed(worktreeID: worktreeID, tabID: TabID(rawValue: tabID)),
        responseFD: responseFD, timeoutSeconds: timeoutSeconds, state: &state)
    case .tabSend(let tabID, let input):
      guard validateTab(worktreeID: worktreeID, tabID: tabID, state: &state) else { return .none }
      if requiresInputConfirmation(state: state, bypassConfirmation: bypassConfirmation) {
        return presentDeeplinkConfirmation(
          worktreeID: worktreeID, responseFD: responseFD, timeoutSeconds: timeoutSeconds,
          action: action, state: &state, background: background)
      }
      // Its own id, so two sends to one tab settle separately.
      state.commandAckGeneration += 1
      let requestID = state.commandAckGeneration
      let effect = sendTerminalCommand(worktreeID: worktreeID, state: &state) { worktree in
        .sendInput(
          worktree, tabID: TabID(rawValue: tabID), input: input, focusing: !background, requestID: requestID)
      }
      return awaitingCompletion(
        effect, match: .tabInputSent(requestID: requestID),
        responseFD: responseFD, timeoutSeconds: timeoutSeconds, state: &state)
    case .tabDestroy(let tabID):
      guard validateTab(worktreeID: worktreeID, tabID: tabID, state: &state) else { return .none }
      guard bypassConfirmation else {
        return presentDeeplinkConfirmation(
          worktreeID: worktreeID,
          responseFD: responseFD,
          timeoutSeconds: timeoutSeconds,
          action: action,
          state: &state,
          background: background)
      }
      let effect = sendTerminalCommand(worktreeID: worktreeID, state: &state) { worktree in
        .destroyTab(worktree, tabID: TabID(rawValue: tabID), focusing: !background)
      }
      return awaitingCompletion(
        effect, match: .tabRemoved(worktreeID: worktreeID, tabID: TabID(rawValue: tabID)),
        responseFD: responseFD, timeoutSeconds: timeoutSeconds, state: &state)
    case .surface(let tabID, let surfaceID, let input):
      guard validateSurface(worktreeID: worktreeID, tabID: tabID, surfaceID: surfaceID, state: &state) else {
        return .none
      }
      if let input, !input.isEmpty,
        requiresInputConfirmation(state: state, bypassConfirmation: bypassConfirmation)
      {
        return presentDeeplinkConfirmation(
          worktreeID: worktreeID, responseFD: responseFD, timeoutSeconds: timeoutSeconds,
          action: action, state: &state)
      }
      // Focus has no reliable completion signal (the event only fires when
      // focus actually moves), so this acks immediately.
      return sendTerminalCommand(worktreeID: worktreeID, state: &state) { worktree in
        .focusSurface(worktree, tabID: TabID(rawValue: tabID), surfaceID: surfaceID, input: input)
      }
    case .surfaceSplit(let tabID, let surfaceID, let direction, let input, let id):
      guard validateSurface(worktreeID: worktreeID, tabID: tabID, surfaceID: surfaceID, state: &state) else {
        return .none
      }
      // Reject explicit IDs colliding with a tab or content id in any worktree
      // (the runtime and hibernation key globally), or an in-flight split, so a
      // duplicate id can't have one split resolve the other's ack.
      if let id,
        terminalClient.surfaceExistsInWorktree(worktreeID, id)
          || terminalClient.idExistsAnywhere(id)
          || Self.hasPendingCreationAck(id: id, state: state)
      {
        state.alert = AlertState {
          TextState("Surface ID already exists")
        } actions: {
          ButtonState(role: .cancel, action: .dismiss) { TextState("OK") }
        } message: {
          TextState("A surface with ID \(id.uuidString) already exists.")
        }
        return .none
      }
      if let input, !input.isEmpty,
        requiresInputConfirmation(state: state, bypassConfirmation: bypassConfirmation)
      {
        return presentDeeplinkConfirmation(
          worktreeID: worktreeID, responseFD: responseFD, timeoutSeconds: timeoutSeconds,
          action: action, state: &state, background: background)
      }
      let effect = sendTerminalCommand(worktreeID: worktreeID, state: &state) { worktree in
        .splitSurface(
          worktree, tabID: TabID(rawValue: tabID), surfaceID: surfaceID,
          direction: direction, input: input, id: id, focusing: !background)
      }
      return awaitingCompletion(
        effect, match: id.map { .surfaceSplit(worktreeID: worktreeID, surfaceID: $0) },
        responseFD: responseFD, timeoutSeconds: timeoutSeconds, state: &state)
    case .surfaceDestroy(let tabID, let surfaceID):
      guard validateSurface(worktreeID: worktreeID, tabID: tabID, surfaceID: surfaceID, state: &state) else {
        return .none
      }
      guard bypassConfirmation else {
        return presentDeeplinkConfirmation(
          worktreeID: worktreeID,
          responseFD: responseFD,
          timeoutSeconds: timeoutSeconds,
          action: action,
          state: &state,
          background: background)
      }
      let effect = sendTerminalCommand(worktreeID: worktreeID, state: &state) { worktree in
        .destroySurface(
          worktree, tabID: TabID(rawValue: tabID), surfaceID: surfaceID, focusing: !background)
      }
      return awaitingCompletion(
        effect, match: .surfaceClosed(worktreeID: worktreeID, surfaceID: surfaceID),
        responseFD: responseFD, timeoutSeconds: timeoutSeconds, state: &state)
    case .tabMove(let tabID, let direction):
      guard validateTab(worktreeID: worktreeID, tabID: tabID, state: &state) else { return .none }
      // A single-tab or windowed pane refuses the move; report that instead of
      // a phantom success.
      guard terminalClient.canMoveTabToNewSplit(worktreeID, tabID) else {
        deeplinkLogger.warning("Tab \(tabID) cannot move to a new split in worktree \(worktreeID)")
        state.alert = AlertState {
          TextState("Tab cannot be moved")
        } actions: {
          ButtonState(role: .cancel, action: .dismiss) { TextState("OK") }
        } message: {
          TextState("Its pane has only this tab, or is in window mode, so there is nothing to split off.")
        }
        return .none
      }
      // Layout topology has no distinct completion signal, so this acks immediately.
      return sendTerminalCommand(worktreeID: worktreeID, state: &state) { worktree in
        .moveTabToSplit(worktree, tabID: tabID, direction: direction, focusing: !background)
      }
    case .paneFocus(let token):
      guard validatePane(worktreeID: worktreeID, token: token, state: &state) else { return .none }
      return sendTerminalCommand(worktreeID: worktreeID, state: &state) { worktree in
        .focusPane(worktree, paneToken: token)
      }
    case .paneFocusDirection(let direction):
      return sendTerminalCommand(worktreeID: worktreeID, state: &state) { worktree in
        .focusSplit(worktree, direction: direction)
      }
    case .paneSplit(let token, let direction, let input, let id):
      guard validatePane(worktreeID: worktreeID, token: token, state: &state) else { return .none }
      // Reject explicit IDs colliding with a tab or content id in any worktree
      // (the runtime and hibernation key globally), or an in-flight split, so a
      // duplicate id can't have one split resolve the other's ack.
      if let id,
        terminalClient.surfaceExistsInWorktree(worktreeID, id)
          || terminalClient.idExistsAnywhere(id)
          || Self.hasPendingCreationAck(id: id, state: state)
      {
        state.alert = AlertState {
          TextState("Surface ID already exists")
        } actions: {
          ButtonState(role: .cancel, action: .dismiss) { TextState("OK") }
        } message: {
          TextState("A surface with ID \(id.uuidString) already exists.")
        }
        return .none
      }
      if let input, !input.isEmpty,
        requiresInputConfirmation(state: state, bypassConfirmation: bypassConfirmation)
      {
        return presentDeeplinkConfirmation(
          worktreeID: worktreeID, responseFD: responseFD, timeoutSeconds: timeoutSeconds,
          action: action, state: &state, background: background)
      }
      let effect = sendTerminalCommand(worktreeID: worktreeID, state: &state) { worktree in
        .splitPane(
          worktree, paneToken: token, direction: direction, input: input, id: id, focusing: !background)
      }
      return awaitingCompletion(
        effect, match: id.map { .surfaceSplit(worktreeID: worktreeID, surfaceID: $0) },
        responseFD: responseFD, timeoutSeconds: timeoutSeconds, state: &state)
    case .paneDestroy(let token):
      guard validatePane(worktreeID: worktreeID, token: token, state: &state) else { return .none }
      guard bypassConfirmation else {
        return presentDeeplinkConfirmation(
          worktreeID: worktreeID,
          responseFD: responseFD,
          timeoutSeconds: timeoutSeconds,
          action: action,
          state: &state,
          background: background)
      }
      return sendTerminalCommand(worktreeID: worktreeID, state: &state) { worktree in
        .closePane(worktree, paneToken: token)
      }
    case .paneZoom(let token):
      guard validatePane(worktreeID: worktreeID, token: token, state: &state) else { return .none }
      return sendTerminalCommand(worktreeID: worktreeID, state: &state) { worktree in
        .toggleZoomPane(worktree, paneToken: token)
      }
    case .paneWindow(let token):
      guard validatePane(worktreeID: worktreeID, token: token, state: &state) else { return .none }
      return sendTerminalCommand(worktreeID: worktreeID, state: &state) { worktree in
        .toggleWindowModeForPane(worktree, paneToken: token)
      }
    case .paneEqualize:
      return sendTerminalCommand(worktreeID: worktreeID, state: &state) { worktree in
        .equalizeSplits(worktree)
      }
    }
  }

  private func runScriptDeeplinkEffect(
    worktreeID: Worktree.ID,
    scriptID: UUID,
    state: inout State,
    bypassConfirmation: Bool,
    responseFD: Int32?,
    timeoutSeconds: Int = defaultCommandTimeoutSeconds,
    background: Bool = false
  ) -> Effect<Action> {
    // Read scripts from storage so cross-worktree deeplinks are selection-agnostic.
    guard let worktree = state.repositories.worktree(for: worktreeID) else {
      state.alert = worktreeNotFoundAlert()
      return .none
    }
    guard let definition = resolveScript(scriptID: scriptID, in: worktree) else {
      state.alert = scriptAlert(
        title: "Script not found",
        message: "No script matching the deeplink could be found. It may have been removed."
      )
      return .none
    }
    let trimmed = definition.command.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else {
      state.alert = scriptAlert(
        title: "Script has no command",
        message: "\"\(definition.displayName)\" has an empty command. Configure it in Settings first."
      )
      return .none
    }
    guard state.repositories.sidebarItems[id: worktreeID]?.runningScripts[id: scriptID] == nil else {
      state.alert = scriptAlert(
        title: "Script already running",
        message: "\"\(definition.displayName)\" is already running in this worktree."
      )
      return .none
    }
    if requiresInputConfirmation(state: state, bypassConfirmation: bypassConfirmation) {
      return presentDeeplinkConfirmation(
        worktreeID: worktreeID,
        responseFD: responseFD,
        timeoutSeconds: timeoutSeconds,
        action: .runScript(scriptID: scriptID),
        state: &state,
        background: background
      )
    }
    let terminalClient = terminalClient
    // The row's `runningScripts` reconciles from the terminal's projection
    // once the script tab is tracked; no optimistic mirror write (#573).
    return .run { _ in
      await terminalClient.send(
        .runBlockingScript(
          worktree, kind: .script(definition), script: definition.command, focusing: !background)
      )
    }
  }

  /// Run Script in a row's menu, for a worktree that need not be selected.
  func runPrimaryScriptEffect(worktreeID: Worktree.ID, state: State) -> Effect<Action> {
    guard let worktree = state.repositories.worktree(for: worktreeID), !worktree.isMissing,
      let repositoryID = state.repositories.repositoryID(containing: worktreeID)
    else { return .none }
    guard let definition = mergedScripts(in: worktree).primaryScript,
      !definition.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return .send(.settings(.setSelection(.repositoryScripts(repositoryID.rawValue)))) }
    guard state.repositories.sidebarItems[id: worktreeID]?.runningScripts[id: definition.id] == nil else {
      return .none
    }
    return .run { [terminalClient] _ in
      await terminalClient.send(.runBlockingScript(worktree, kind: .script(definition), script: definition.command))
    }
  }

  private func stopScriptDeeplinkEffect(
    worktreeID: Worktree.ID,
    scriptID: UUID,
    state: inout State,
    bypassConfirmation: Bool,
    background: Bool = false
  ) -> Effect<Action> {
    // Read scripts from storage so cross-worktree deeplinks are selection-agnostic.
    guard let worktree = state.repositories.worktree(for: worktreeID) else {
      state.alert = worktreeNotFoundAlert()
      return .none
    }
    guard let definition = resolveScript(scriptID: scriptID, in: worktree) else {
      state.alert = scriptAlert(
        title: "Script not found",
        message: "No script matching the deeplink could be found. It may have been removed."
      )
      return .none
    }
    let runningScripts = state.repositories.sidebarItems[id: worktreeID]?.runningScripts ?? []
    guard runningScripts[id: scriptID] != nil else {
      state.alert = scriptAlert(
        title: "Script not running",
        message: "\"\(definition.displayName)\" is not currently running in this worktree."
      )
      return .none
    }
    guard bypassConfirmation else {
      return presentDeeplinkConfirmation(
        worktreeID: worktreeID, action: .stopScript(scriptID: scriptID), state: &state, background: background)
    }
    let terminalClient = terminalClient
    return .run { _ in
      await terminalClient.send(
        .stopScript(worktree, definitionID: scriptID, focusing: !background))
    }
  }

  func pruneScriptRecencyEffect(state: State) -> Effect<Action> {
    let ids = CommandPaletteFeature.recencyRetentionIDs(
      from: state.repositories.repositories,
      scripts: state.allScripts
    )
    return .send(.commandPalette(.pruneRecency(ids)))
  }

  /// The worktree's repo scripts merged over the user's globals, repo winning on ID
  /// collisions. `currentSettings()`, not `@SharedReader(.repositorySettings(...))`: a
  /// deeplink must act on the script the file names today, not the one it named when
  /// the terminal opened.
  private func mergedScripts(in worktree: Worktree) -> [ScriptDefinition] {
    let settings = RepositorySettingsKey(rootURL: worktree.repositoryRootURL, host: worktree.host).currentSettings()
    @SharedReader(.settingsFile) var settingsFile
    return .merged(repo: settings.scripts, global: settingsFile.global.globalScripts)
  }

  /// Resolves a script by ID across the worktree's repo scripts and the user's globals.
  func resolveScript(scriptID: UUID, in worktree: Worktree) -> ScriptDefinition? {
    mergedScripts(in: worktree).first(where: { $0.id == scriptID })
  }

  /// The repo open-file script, else the global one; repo wins. Reads the repo via
  /// `currentSettings()` (fresh from disk) so a double-click uses today's script. A blank
  /// value counts as unset; "" means "use the system default app".
  func resolveOpenFileScript(in worktree: Worktree) -> String {
    let repositorySettings = RepositorySettingsKey(
      rootURL: worktree.repositoryRootURL,
      host: worktree.host
    ).currentSettings()
    if !repositorySettings.openFileScript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
      return repositorySettings.openFileScript
    }
    @SharedReader(.settingsFile) var settingsFile
    let global = settingsFile.global.openFileScript
    return global.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : global
  }

  /// The script with the file's path exported as `SUPACODE_FILE_PATH`, quoted so it stays literal.
  static func openFileCommandInput(script: String, fileURL: URL) -> String {
    let quotedPath = BlockingScriptRunner.shellSingleQuoted(fileURL.path(percentEncoded: false))
    return "export SUPACODE_FILE_PATH=\(quotedPath); \(script)"
  }

  private func scriptAlert(title: String, message: String) -> AlertState<Alert> {
    AlertState {
      TextState(title)
    } actions: {
      ButtonState(role: .cancel, action: .dismiss) {
        TextState("OK")
      }
    } message: {
      TextState(message)
    }
  }

  private func worktreeNotFoundAlert() -> AlertState<Alert> {
    AlertState {
      TextState("Worktree not found")
    } actions: {
      ButtonState(role: .cancel, action: .dismiss) {
        TextState("OK")
      }
    } message: {
      TextState("No worktree matching the deeplink could be found. It may have been removed.")
    }
  }

  private func blankTabTitleAlert(message: String) -> AlertState<Alert> {
    AlertState {
      TextState("Tab title is blank")
    } actions: {
      ButtonState(role: .cancel, action: .dismiss) {
        TextState("OK")
      }
    } message: {
      TextState(message)
    }
  }

  private func repositoryNotFoundAlert() -> AlertState<Alert> {
    AlertState {
      TextState("Repository not found")
    } actions: {
      ButtonState(role: .cancel, action: .dismiss) {
        TextState("OK")
      }
    } message: {
      TextState("No repository matching the deeplink could be found.")
    }
  }

  private func deeplinkArchiveWorktreeEffect(
    worktreeID: Worktree.ID,
    action: Deeplink.WorktreeAction,
    state: inout State,
    bypassConfirmation: Bool,
    responseFD: Int32? = nil,
    timeoutSeconds: Int = defaultCommandTimeoutSeconds,
    background: Bool = false
  ) -> Effect<Action> {
    guard let repositoryID = resolveRepositoryID(for: worktreeID, label: "archive", state: &state) else {
      return .none
    }
    guard let repository = state.repositories.repositories[id: repositoryID],
      let worktree = repository.worktrees[id: worktreeID]
    else {
      state.alert = scriptAlert(
        title: "Archive failed",
        message: "The worktree could not be found. It may have already been removed.")
      return .none
    }
    // Defense in depth: the bypass path reaches `archiveWorktreeConfirmed`, which has no folder guard of its own.
    guard repository.isGitRepository else {
      let copy = RepositoriesFeature.FolderIncompatibleAction.archive.alertCopy
      state.alert = scriptAlert(title: copy.title, message: copy.message)
      return .none
    }
    guard !state.repositories.isMainWorktree(worktree) else {
      state.alert = scriptAlert(
        title: "Archive not allowed", message: "Archiving the main worktree is not allowed.")
      return .none
    }
    // Already archived: nothing to do, so the command reports success without a dialog.
    guard !state.repositories.isWorktreeArchived(worktreeID) else { return .none }
    let lifecycle = state.repositories.sidebarItems[id: worktreeID]?.lifecycle ?? .idle
    guard !lifecycle.isTerminating else {
      state.alert = scriptAlert(
        title: "Archive unavailable",
        message: "\"\(worktree.name)\" can't be archived right now (another operation is in progress).")
      return .none
    }
    // Without a dialog the ack still waits for the archive, so the CLI exit code stays honest.
    if bypassConfirmation {
      return awaitingCompletion(
        .send(.repositories(.archiveWorktreeConfirmed(worktreeID, repositoryID, background: background))),
        match: .worktreeArchived(worktreeID: worktreeID),
        responseFD: responseFD, timeoutSeconds: timeoutSeconds, state: &state)
    }
    return presentDeeplinkConfirmation(
      worktreeID: worktreeID,
      responseFD: responseFD,
      timeoutSeconds: timeoutSeconds,
      action: action,
      state: &state,
      background: background
    )
  }

  private func deeplinkDeleteWorktreeEffect(
    worktreeID: Worktree.ID,
    action: Deeplink.WorktreeAction,
    state: inout State,
    bypassConfirmation: Bool,
    responseFD: Int32? = nil,
    timeoutSeconds: Int = defaultCommandTimeoutSeconds,
    background: Bool = false
  ) -> Effect<Action> {
    guard let repositoryID = resolveRepositoryID(for: worktreeID, label: "delete", state: &state) else {
      return .none
    }
    // Folder repos have a synthesized main-worktree whose
    // `workingDirectory == rootURL`, so `isMainWorktree(worktree)`
    // is true by geometry — rejecting them here would show a
    // misleading "main worktree" alert and prevent folders from
    // ever being removed via deeplink. Route folder targets to
    // `.requestDeleteSidebarItems([target])` so the 3-button folder
    // alert pipeline (Remove / Delete / Cancel) handles the
    // confirmation and the batch aggregator drains normally.
    let repository = state.repositories.repositories[id: repositoryID]
    let isFolder = repository?.isGitRepository == false
    if let worktree = state.repositories.worktree(for: worktreeID),
      state.repositories.isMainWorktree(worktree),
      !isFolder
    {
      state.alert = AlertState {
        TextState("Delete not allowed")
      } actions: {
        ButtonState(role: .cancel, action: .dismiss) {
          TextState("OK")
        }
      } message: {
        TextState("Deleting the main worktree is not allowed.")
      }
      return .none
    }
    let target = RepositoriesFeature.DeleteWorktreeTarget(
      worktreeID: worktreeID, repositoryID: repositoryID
    )
    if isFolder || !bypassConfirmation,
      waitsAsLink(
        .worktree(id: worktreeID, action: action, background: background), responseFD: responseFD, state: &state)
    {
      return .none
    }
    // `awaitingCompletion` gives the command the next token.
    let origin = DeletionOrigin(
      background: background, ackToken: responseFD == nil ? nil : state.commandAckGeneration + 1)
    if isFolder {
      // A folder already removing / not idle, or one whose question would wait
      // unseen behind another dialog, has no usable completion signal, so reject it now.
      let folderEligible =
        state.repositories.removingRepositoryIDs[repositoryID] == nil
        && !state.repositories.isShowingDialog
        && (state.repositories.sidebarItems[id: worktreeID]?.lifecycle ?? .idle) == .idle
      guard folderEligible else {
        let folderName = state.repositories.repositoryName(for: repositoryID) ?? "This folder"
        state.alert = AlertState {
          TextState("Delete unavailable")
        } actions: {
          ButtonState(role: .cancel, action: .dismiss) { TextState("OK") }
        } message: {
          TextState("\(folderName) can't be deleted right now (another operation is in progress).")
        }
        return .none
      }
      // Folders always surface the 3-button confirmation so users
      // can pick between `.folderUnlink` (drop from sidebar, stay
      // on disk) and `.folderTrash` (move to Trash). The deeplink
      // `bypassConfirmation` flag still shows it — there's no
      // reasonable default disposition for folders. Hold the ack until
      // the removal completes (or the user cancels) instead of acking
      // success while the confirmation is still on screen.
      state.isOpeningQuestion = true
      return awaitingCompletion(
        .send(.repositories(.requestDeleteSidebarItems([target], origin: origin))),
        match: .folderRemoved(repositoryID: repositoryID),
        responseFD: responseFD, timeoutSeconds: timeoutSeconds, state: &state)
    }
    let worktreeName = state.repositories.worktree(for: worktreeID)?.name ?? worktreeID.rawValue
    // A worktree already winding down hits deleteSidebarItemConfirmed's re-entry
    // guard, which no-ops with no completion event, so an ack could only time out.
    let lifecycle = state.repositories.sidebarItems[id: worktreeID]?.lifecycle ?? .idle
    guard !lifecycle.isTerminating else {
      state.alert = AlertState {
        TextState("Delete unavailable")
      } actions: {
        ButtonState(role: .cancel, action: .dismiss) { TextState("OK") }
      } message: {
        TextState("\"\(worktreeName)\" can't be deleted right now (another operation is in progress).")
      }
      return .none
    }
    guard bypassConfirmation else {
      // The one question every delete asks. While another dialog is open it would
      // not appear and the ack could only time out.
      guard !state.isAsking else {
        state.alert = AlertState {
          TextState("Delete unavailable")
        } actions: {
          ButtonState(role: .cancel, action: .dismiss) { TextState("OK") }
        } message: {
          TextState("\"\(worktreeName)\" can't be deleted right now (another dialog is open).")
        }
        return .none
      }
      state.isOpeningQuestion = true
      return awaitingCompletion(
        .send(.repositories(.requestDeleteSidebarItems([target], origin: origin))),
        match: .worktreeRemoved(worktreeID: worktreeID),
        responseFD: responseFD, timeoutSeconds: timeoutSeconds, state: &state)
    }
    return awaitingCompletion(
      .send(.repositories(.deleteSidebarItemConfirmed(worktreeID, repositoryID, background: background))),
      match: .worktreeRemoved(worktreeID: worktreeID),
      responseFD: responseFD, timeoutSeconds: timeoutSeconds, state: &state)
  }

  private func resolveRepositoryID(
    for worktreeID: Worktree.ID,
    label: String,
    state: inout State
  ) -> Repository.ID? {
    guard let repositoryID = state.repositories.repositoryID(containing: worktreeID) else {
      deeplinkLogger.warning("Repository not found for worktree \(worktreeID) during \(label)")
      state.alert = AlertState {
        TextState("\(label.capitalized) failed")
      } actions: {
        ButtonState(role: .cancel, action: .dismiss) {
          TextState("OK")
        }
      } message: {
        TextState("Could not resolve the repository for this worktree.")
      }
      return nil
    }
    return repositoryID
  }

  private func storedWorktreeAppearance(
    worktreeID: Worktree.ID,
    repositoryID: Repository.ID,
    state: State
  ) -> (title: String?, color: RepositoryColor?) {
    let bucket = state.repositories.sidebar.currentBucket(of: worktreeID, in: repositoryID)
    let item = bucket.flatMap {
      state.repositories.sidebar.sections[repositoryID]?.buckets[$0]?.items[worktreeID]
    }
    return (item?.title, item?.color)
  }

  private static func normalizedWorktreeTitle(_ title: String) -> String? {
    // Collapse control whitespace so the stored title round-trips through the
    // CLI's line-based read output (which strips tab / newline / CR).
    let collapsed = title.replacing("\t", with: " ").replacing("\n", with: " ").replacing("\r", with: " ")
    let trimmed = collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    return trimmed.isEmpty ? nil : trimmed
  }

  // MARK: Confirmation helpers.

  /// Returns `true` when confirmation has not been bypassed (via policy or re-dispatch).
  private func requiresInputConfirmation(
    state: State,
    bypassConfirmation: Bool
  ) -> Bool {
    !bypassConfirmation
  }

  // MARK: Terminal command dispatch.

  private func sendTerminalCommand(
    worktreeID: Worktree.ID,
    state: inout State,
    command: (Worktree) -> TerminalClient.Command
  ) -> Effect<Action> {
    guard let worktree = state.repositories.worktree(for: worktreeID) else {
      deeplinkLogger.warning("Worktree \(worktreeID) vanished before terminal command could be dispatched.")
      // Alert so the CLI socket response surfaces a real error instead of silent ok=true.
      state.alert = worktreeNotFoundAlert()
      return .none
    }
    let cmd = command(worktree)
    let terminalClient = terminalClient
    return .run { _ in await terminalClient.send(cmd) }
  }

  /// Captures alerts raised by the current socket command and converts them into
  /// the command's error, never a dialog: the CLI is the error channel for a CLI
  /// command, and a modal would interrupt whatever the user is doing in the app
  /// for a failure they already see on stderr. The alert in place before the
  /// command is always put back, so a command never displaces or inherits one.
  private func isolateSocketCommandAlert(
    responseFD: Int32?,
    state: inout State,
    operation: (inout State) -> Effect<Action>
  ) -> (effect: Effect<Action>, error: String?) {
    guard responseFD != nil else { return (operation(&state), nil) }
    let previousAlert = state.alert
    state.alert = nil
    let effect = operation(&state)
    let error = state.alert.map(extractAlertMessage)
    state.alert = previousAlert
    return (effect, error)
  }

  /// Extracts a human-readable message from an alert state for CLI error responses.
  private func extractAlertMessage(_ alert: AlertState<Alert>?) -> String {
    guard let alert else { return "Command failed." }
    // TextState.customDumpValue returns the plain string for verbatim content.
    let raw =
      (alert.message?.customDumpValue as? String)
      ?? (alert.title.customDumpValue as? String)
    return raw?.isEmpty == false ? raw! : "Command failed."
  }

  /// Sends a socket response on the given FD and closes it.
  private func sendSocketResponse(
    clientFD: Int32,
    ok succeeded: Bool,
    error: String? = nil,
    resourceID: String? = nil
  ) -> Effect<Action> {
    .run { _ in
      AgentHookSocketServer.sendCommandResponse(
        clientFD: clientFD, ok: succeeded, error: error, resourceID: resourceID)
    }
  }

  /// Closes any pending `responseFD` stored in the confirmation dialog so the CLI does not hang.
  func drainPendingResponseFD(
    state: inout State,
    error: String
  ) -> Effect<Action> {
    guard let clientFD = state.deeplinkInputConfirmation?.responseFD else { return .none }
    state.deeplinkInputConfirmation?.responseFD = nil
    return sendSocketResponse(clientFD: clientFD, ok: false, error: error)
  }

  // MARK: Deferred completion acks.

  /// Prefix for the synthetic worktree id that correlates a CLI worktree-new ack
  /// to its creation. Never collides with a real worktree id (a filesystem path).
  private static let cliPendingWorktreePrefix = "pending:cli-"

  /// Parses the `timeout` query item (seconds) the CLI embeds in command
  /// deeplinks. Falls back to the default; clamps negatives to 0 (indefinite).
  private static func parseTimeoutSeconds(from url: URL) -> Int {
    guard
      let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?
        .queryItems?.first(where: { $0.name == "timeout" })?.value,
      let seconds = Int(raw)
    else {
      return defaultCommandTimeoutSeconds
    }
    return max(seconds, 0)
  }

  /// Percent-encodes a resource id the same way the socket query handlers do,
  /// so a returned id round-trips as a `-w` / `-r` argument.
  static func percentEncodedID(_ rawValue: String) -> String {
    let allowed = CharacterSet.urlPathAllowed.subtracting(.init(charactersIn: "/"))
    return rawValue.addingPercentEncoding(withAllowedCharacters: allowed) ?? rawValue
  }

  /// True when a creation ack (tab new / surface split) is already pending for
  /// `id`, so a duplicate explicit id can't have one creation resolve the other.
  private static func hasPendingCreationAck(id: UUID?, state: State) -> Bool {
    guard let id else { return false }
    return state.pendingCommandAcks.contains { ack in
      switch ack.match {
      case .tabInWorktree(_, let tabID): return tabID == id
      case .surfaceSplit(_, let surfaceID): return surfaceID == id
      default: return false
      }
    }
  }

  /// Registers a deferred completion ack and merges in its watchdog. A `nil`
  /// `match` (e.g. tab-new without a correlatable id) or `nil` `responseFD`
  /// (no socket caller) leaves the ack immediate, returning `effect` unchanged.
  /// So does an alert raised while dispatching (`isolateSocketCommandAlert` clears
  /// the slot first): the command already failed, so no completion signal is coming.
  private func awaitingCompletion(
    _ effect: Effect<Action>,
    match: CompletionMatch?,
    responseFD: Int32?,
    timeoutSeconds: Int,
    state: inout State
  ) -> Effect<Action> {
    guard let responseFD, let match, state.alert == nil else { return effect }
    // One open fd carries one command, so a pending ack here is unexpected.
    // Cancel its watchdog before overwriting so no stale timer lingers.
    var supersede: Effect<Action> = .none
    if let stale = state.pendingCommandAcks[id: responseFD] {
      appLogger.warning("Superseding an unresolved command ack on fd \(responseFD).")
      supersede = .cancel(id: CancelID.commandAck(responseFD, stale.token))
    }
    state.commandAckGeneration += 1
    let token = state.commandAckGeneration
    state.pendingCommandAcks[id: responseFD] = PendingCommandAck(
      responseFD: responseFD, token: token, match: match)
    return .merge(
      supersede,
      effect,
      makeAckTimeoutEffect(responseFD: responseFD, token: token, timeoutSeconds: timeoutSeconds))
  }

  /// Watchdog draining a pending ack with a timeout error if its completion
  /// signal never arrives. `timeoutSeconds <= 0` waits indefinitely.
  private func makeAckTimeoutEffect(
    responseFD: Int32, token: Int, timeoutSeconds: Int
  ) -> Effect<Action> {
    guard timeoutSeconds > 0 else { return .none }
    return .run { [clock] send in
      try await clock.sleep(for: .seconds(timeoutSeconds))
      await send(.commandAckTimedOut(responseFD: responseFD, token: token))
    }
    .cancellable(id: CancelID.commandAck(responseFD, token), cancelInFlight: true)
  }

  /// Drains every pending ack whose match satisfies `predicate`, sending each a
  /// response and cancelling its watchdog. `resourceID` is echoed to the CLI so
  /// a creation command can print the created resource.
  func resolveCommandAcks(
    ok succeeded: Bool,
    error: String? = nil,
    resourceID: String? = nil,
    state: inout State,
    where predicate: (CompletionMatch) -> Bool
  ) -> Effect<Action> {
    let matched = state.pendingCommandAcks.filter { predicate($0.match) }
    guard !matched.isEmpty else { return .none }
    for ack in matched { state.pendingCommandAcks.remove(id: ack.id) }
    return .merge(matched.map { drainAck($0, ok: succeeded, error: error, resourceID: resourceID) })
  }

  /// Answers the command behind a deletion question that will not lead to a deletion.
  func resolveDeletionAck(_ origin: DeletionOrigin?, error: String, state: inout State) -> Effect<Action> {
    guard let token = origin?.ackToken, let ack = state.pendingCommandAcks.first(where: { $0.token == token })
    else { return .none }
    state.pendingCommandAcks.remove(id: ack.id)
    return drainAck(ack, ok: false, error: error)
  }

  /// Sends a response on a pending ack's fd and cancels its watchdog.
  private func drainAck(
    _ ack: PendingCommandAck, ok succeeded: Bool, error: String?, resourceID: String? = nil
  ) -> Effect<Action> {
    .merge(
      sendSocketResponse(
        clientFD: ack.responseFD, ok: succeeded, error: error, resourceID: resourceID),
      .cancel(id: CancelID.commandAck(ack.responseFD, ack.token))
    )
  }

  /// Binds a pending worktree-new ack (registered with its pending id before the
  /// real worktree id was known) to the created worktree id, so its first tab
  /// resolves it.
  func bindWorktreeNewAck(
    pendingID: Worktree.ID, to worktreeID: Worktree.ID, state: inout State
  ) {
    guard
      let responseFD = state.pendingCommandAcks.first(where: { ack in
        if case .worktreeNew(let ackPendingID, nil) = ack.match { return ackPendingID == pendingID }
        return false
      })?.responseFD
    else { return }
    state.pendingCommandAcks[id: responseFD]?.match = .worktreeNew(
      pendingID: pendingID, worktreeID: worktreeID)
  }

  /// Drains all pending acks (used on quit) so no client fd leaks.
  func drainAllCommandAcks(state: inout State, error: String) -> Effect<Action> {
    let acks = state.pendingCommandAcks
    guard !acks.isEmpty else { return .none }
    state.pendingCommandAcks.removeAll()
    return .merge(acks.map { drainAck($0, ok: false, error: error) })
  }

  private func presentDeeplinkConfirmation(
    worktreeID: Worktree.ID,
    responseFD: Int32? = nil,
    timeoutSeconds: Int = defaultCommandTimeoutSeconds,
    action: Deeplink.WorktreeAction,
    state: inout State,
    background: Bool = false
  ) -> Effect<Action> {
    presentLinkQuestion(
      .worktree(id: worktreeID, action: action, background: background),
      responseFD: responseFD, timeoutSeconds: timeoutSeconds, state: &state)
  }

  private func presentLinkQuestion(
    _ link: Deeplink,
    responseFD: Int32? = nil,
    timeoutSeconds: Int = defaultCommandTimeoutSeconds,
    state: inout State
  ) -> Effect<Action> {
    if waitsAsLink(link, responseFD: responseFD, state: &state) { return .none }
    guard let question = deeplinkQuestion(for: link, state: state) else {
      state.alert = worktreeNotFoundAlert()
      return .none
    }
    // Close any previously pending FD so the CLI does not hang.
    let supersededEffect: Effect<Action> =
      state.deeplinkInputConfirmation?.responseFD.map {
        sendSocketResponse(clientFD: $0, ok: false, error: "Superseded by another command.")
      } ?? .none
    // A command takes the place of a link, which then asks again after it.
    if let shown = state.deeplinkInputConfirmation, shown.responseFD == nil {
      state.waitingLinks.insert(shown.link, at: 0)
    }
    state.confirmationGeneration += 1
    let token = state.confirmationGeneration
    state.deeplinkInputConfirmation = DeeplinkInputConfirmationFeature.State(
      link: link,
      place: place(of: link, state: state),
      question: question,
      responseFD: responseFD,
      timeoutSeconds: timeoutSeconds,
      timeoutToken: token,
      waitingLinks: state.waitingLinks.count
    )
    // A socket-backed dialog left open would strand its fd, so time it out on the
    // same budget. Always cancel the prior dialog's watchdog, even when this
    // replacement starts none, so a superseded watchdog can't outlive its dialog.
    let cancelPrior: Effect<Action> = .cancel(id: CancelID.deeplinkConfirmationTimeout)
    let watchdog: Effect<Action>
    if let responseFD, timeoutSeconds > 0 {
      watchdog = .run { [clock] send in
        try await clock.sleep(for: .seconds(timeoutSeconds))
        await send(.deeplinkConfirmationTimedOut(responseFD: responseFD, token: token))
      }
      .cancellable(id: CancelID.deeplinkConfirmationTimeout, cancelInFlight: true)
    } else {
      watchdog = .none
    }
    return .merge(cancelPrior, supersededEffect, watchdog)
  }

  /// The repository `link` is about, and its host when that is another computer.
  private func place(of link: Deeplink, state: State) -> String? {
    let repositoryID: Repository.ID? =
      switch link {
      case .worktree(let worktreeID, _, _): state.repositories.repositoryID(containing: worktreeID)
      case .repoWorktreeNew(let repositoryID, _, _, _, _, _, _, _, _, _): repositoryID
      default: nil
      }
    guard let repositoryID, let name = state.repositories.distinctRepositoryName(for: repositoryID) else { return nil }
    let host = state.repositories.repositories[id: repositoryID]?.host
    return name + (host.map { " on \($0.displayAuthority)" } ?? "")
  }

  /// The words of the question for `link`, about what is there now.
  private func deeplinkQuestion(for link: Deeplink, state: State) -> DeeplinkQuestion? {
    switch link {
    case .worktree(let worktreeID, let action, _):
      return deeplinkQuestion(for: action, worktreeID: worktreeID, state: state)
    case .repoOpen(let path):
      return .opening(path)
    case .repoWorktreeNew(
      let repositoryID, let branch, let baseRef, let upstream, let fetchOrigin, let name, let path, _, _, let reuses):
      guard let repository = state.repositories.repositories[id: repositoryID] else { return nil }
      let settings = RepositorySettingsKey(rootURL: repository.rootURL, host: repository.host).currentSettings()
      @Shared(.settingsFile) var settingsFile
      let parent = SupacodePaths.worktreeBaseDirectory(
        for: repository.rootURL, globalDefaultPath: settingsFile.global.defaultWorktreeBaseDirectoryPath,
        repositoryOverridePath: settings.worktreeBaseDirectoryPath)
      // Without a branch the link's other wishes are not used either.
      var worktree = DeeplinkQuestion.NewWorktree(branch: branch, reusesBranch: reuses)
      worktree.base = branch.flatMap { _ in baseRef } ?? settings.worktreeBaseRef
      worktree.upstream = upstream
      worktree.fetches = branch == nil ? settingsFile.global.fetchOriginBeforeWorktreeCreation : fetchOrigin
      worktree.script = settings.setupScript
      if let branch, repository.host == nil {
        worktree.folder =
          SupacodePaths.previewWorktreeDirectory(
            defaultBaseDirectory: parent, repositoryRootURL: repository.rootURL, nameOverride: name,
            pathOverride: path, branchName: branch
          ).path(percentEncoded: false)
      } else if branch != nil {
        worktree.folder = [path, name ?? branch].compactMap(\.self).joined(separator: "/")
      } else if repository.host == nil {
        worktree.folder = parent.path(percentEncoded: false)
      }
      return .creating(worktree)
    default:
      return nil
    }
  }

  private func deeplinkQuestion(
    for action: Deeplink.WorktreeAction, worktreeID: Worktree.ID, state: State
  ) -> DeeplinkQuestion? {
    guard let worktree = state.repositories.worktree(for: worktreeID) else { return nil }
    let row = state.repositories.sidebarItems[id: worktreeID]
    let layout = state.terminals.layouts[id: worktreeID]?.layout
    var subject = DeeplinkQuestion.Subject(worktree: worktree.name)
    var tabs: [TabItem] = []
    switch action {
    case .runScript(let scriptID):
      subject.script = resolveScript(scriptID: scriptID, in: worktree)
    case .stopScript(let scriptID):
      subject.stoppedScripts = (row?.startedScripts ?? []).filter { $0.id == scriptID }
    case .stop:
      let runs = Set(mergedScripts(in: worktree).filter { $0.kind == .run }.map(\.id))
      subject.stoppedScripts = (row?.startedScripts ?? []).filter { runs.contains($0.id) }
    case .archive:
      subject = state.repositories.archiveSubject(of: worktree)
      return DeeplinkQuestion.text(for: action, subject: subject)
    case .tabSend(let tabID, _), .tabDestroy(let tabID):
      let id = TabID(rawValue: tabID)
      tabs = [layout?.pane(containingTab: id)?.tabs[id: id]].compactMap(\.self)
    case .surface(let tabID, let surfaceID, _), .surfaceDestroy(let tabID, let surfaceID):
      // The terminal decides, as it does when the action runs; the tab is a hint.
      let id = TabID(rawValue: tabID)
      let tab =
        layout?.tab(containingContent: ContentID(rawValue: surfaceID))?.tab
        ?? layout?.pane(containingTab: id)?.tabs[id: id]
      tabs = [tab].compactMap(\.self)
    case .paneDestroy(let token):
      tabs = layout?.pane(forToken: token)?.tabs.elements ?? []
    default:
      break
    }
    subject.tabs = tabs.map { $0.customTitle ?? $0.title }.filter { !$0.isEmpty }
    subject.surfaces = Set(tabs.map(\.content.id.rawValue))
    subject.agents = (row?.agentSnapshot.statuses ?? []).compactMap(\.interrupted)
      .filter { subject.surfaces.contains($0.surfaceID) }
    return DeeplinkQuestion.text(for: action, subject: subject)
  }

  private static let maxWaitingLinks = 10

  /// Whether a link has to wait for the question on the screen. A command is answered at once instead.
  private func waitsAsLink(_ link: Deeplink, responseFD: Int32?, state: inout State) -> Bool {
    guard responseFD == nil, state.isAsking else { return false }
    let shown = state.deeplinkInputConfirmation
    let isShown = shown?.responseFD == nil && shown?.link == link
    // The same link clicked twice asks once.
    if !isShown, !state.waitingLinks.contains(link) {
      if state.waitingLinks.count < Self.maxWaitingLinks {
        state.waitingLinks.append(link)
        let count = state.waitingLinks.count
        state.deeplinkInputConfirmation?.waitingLinks = count
      } else {
        deeplinkLogger.warning("Dropping a link: \(Self.maxWaitingLinks) are waiting already.")
      }
    }
    return true
  }

  /// Shows the waiting links in the order they came, the next one once nothing else is on the screen.
  var waitingLinksReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .repositories(.requestDeleteSidebarItems), .repositories(.createRandomWorktreeInRepository):
        state.isOpeningQuestion = false
      default: break
      }
      var effects: [Effect<Action>] = []
      while !state.waitingLinks.isEmpty, !state.isAsking {
        let link = state.waitingLinks.removeFirst()
        effects.append(handleDeeplink(link, state: &state))
      }
      return .merge(effects)
    }
  }

  // MARK: Validation helpers.

  /// Validates that a pane token (a pane, tab, or content id) resolves to a pane
  /// in the worktree, showing an alert if not. Keeps the CLI ack honest instead
  /// of reporting a silent no-op as success.
  private func validatePane(
    worktreeID: Worktree.ID,
    token: UUID,
    state: inout State
  ) -> Bool {
    guard terminalClient.paneExists(worktreeID, token) else {
      deeplinkLogger.warning("Pane token \(token) not found in worktree \(worktreeID)")
      state.alert = AlertState {
        TextState("Pane not found")
      } actions: {
        ButtonState(role: .cancel, action: .dismiss) {
          TextState("OK")
        }
      } message: {
        TextState("No pane matching the deeplink could be found. It may have been closed.")
      }
      return false
    }
    return true
  }

  /// Validates that a tab exists in the given worktree, showing an alert if not.
  private func validateTab(
    worktreeID: Worktree.ID,
    tabID: UUID,
    state: inout State
  ) -> Bool {
    guard terminalClient.tabExists(worktreeID, TabID(rawValue: tabID)) else {
      deeplinkLogger.warning("Tab \(tabID) not found in worktree \(worktreeID)")
      state.alert = AlertState {
        TextState("Tab not found")
      } actions: {
        ButtonState(role: .cancel, action: .dismiss) {
          TextState("OK")
        }
      } message: {
        TextState("No tab matching the deeplink could be found. It may have been closed.")
      }
      return false
    }
    return true
  }

  /// Validates that a tab and surface exist in the given worktree, showing an alert if not.
  private func validateSurface(
    worktreeID: Worktree.ID,
    tabID: UUID,
    surfaceID: UUID,
    state: inout State
  ) -> Bool {
    // Surface-first: the tab segment is a hint. Migration moves surfaces
    // between tabs and long-running shells hold stale pairs by design, so a
    // resolvable surface is valid wherever it lives now.
    if terminalClient.surfaceExistsInWorktree(worktreeID, surfaceID) {
      return true
    }
    guard validateTab(worktreeID: worktreeID, tabID: tabID, state: &state) else { return false }
    guard terminalClient.surfaceExists(worktreeID, TabID(rawValue: tabID), surfaceID) else {
      deeplinkLogger.warning("Surface \(surfaceID) not found in tab \(tabID) of worktree \(worktreeID)")
      state.alert = AlertState {
        TextState("Surface not found")
      } actions: {
        ButtonState(role: .cancel, action: .dismiss) {
          TextState("OK")
        }
      } message: {
        TextState("No surface matching the deeplink could be found. It may have been closed.")
      }
      return false
    }
    return true
  }

  /// Resolves a worktree ID, trying the raw value first then appending a trailing
  /// slash since stored IDs derived from `standardizedFileURL` for directories
  /// include one, then the pending → real map so an id captured during creation
  /// keeps working after the swap.
  private func resolveWorktreeID(
    _ rawID: Worktree.ID,
    state: State
  ) -> Worktree.ID {
    guard state.repositories.worktree(for: rawID) == nil else { return rawID }
    let alternate = WorktreeID(rawID.rawValue + "/")
    if state.repositories.worktree(for: alternate) != nil { return alternate }
    return state.repositories.resolvedWorktreeID(for: rawID)
  }

  // MARK: Settings deeplink.

  private func handleSettingsDeeplink(section: Deeplink.DeeplinkSettingsSection?) -> Effect<Action> {
    guard let section else {
      return .send(.settings(.setSelection(.general)))
    }
    let settingsSection: SettingsSection =
      switch section {
      case .general: .general
      case .notifications: .notifications
      case .worktrees: .worktree
      case .developer: .developer
      case .shortcuts: .shortcuts
      case .scripts: .scripts
      // `github` stays a permanent parsing alias for the Git Forges pane.
      case .github: .forges
      case .forges: .forges
      }
    return .send(.settings(.setSelection(settingsSection)))
  }

  /// Builds a `supacode://worktree/<id>/surface/<tabID>/<surfaceID>` URL for a
  /// notification whose surface is known; falls back to the worktree-level
  /// URL when the tab containing the surface can no longer be resolved.
  func surfaceDeeplinkURL(worktreeID: Worktree.ID, surfaceID: UUID) -> URL? {
    let percentEncodingSet = CharacterSet.urlPathAllowed.subtracting(.init(charactersIn: "/"))
    let encodedWorktreeID =
      worktreeID.rawValue.addingPercentEncoding(withAllowedCharacters: percentEncodingSet) ?? worktreeID.rawValue
    guard let tabID = terminalClient.tabID(worktreeID, surfaceID) else {
      notificationsLogger.debug(
        "Surface \(surfaceID) is no longer attached to a tab in \(worktreeID); "
          + "degrading tap deeplink to the worktree root."
      )
      return urlOrWarn(
        "supacode://worktree/\(encodedWorktreeID)",
        worktreeID: worktreeID,
        surfaceID: surfaceID
      )
    }
    let tabRaw = tabID.rawValue.uuidString
    let surfaceRaw = surfaceID.uuidString
    return urlOrWarn(
      "supacode://worktree/\(encodedWorktreeID)/tab/\(tabRaw)/surface/\(surfaceRaw)",
      worktreeID: worktreeID,
      surfaceID: surfaceID
    )
  }

  private func urlOrWarn(_ string: String, worktreeID: Worktree.ID, surfaceID: UUID) -> URL? {
    guard let url = URL(string: string) else {
      notificationsLogger.warning(
        "Failed to build deeplink URL for worktree \(worktreeID) surface \(surfaceID) from: \(string)"
      )
      return nil
    }
    return url
  }
}
