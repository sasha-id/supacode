import AppKit
import ComposableArchitecture
import Foundation
import OrderedCollections
import SupacodeSettingsFeature
import SupacodeSettingsShared

nonisolated let appLogger = SupaLogger("App")

extension AppFeature {
  enum CancelID {
    static let periodicRefresh = "app.periodicRefresh"
    static let installedOpenActions = "app.installedOpenActions"
    /// Arrow-keying the sidebar re-reads the newly selected repo's settings, so a
    /// held-down key must not queue a read per row it passed through.
    static let worktreeSettings = "app.worktreeSettings"
    static let terminalSelection = "app.terminalSelection"
    /// Watchdog for a deferred completion ack, keyed by the open client fd and
    /// its generation so a recycled fd gets a distinct cancellation id.
    static func commandAck(_ responseFD: Int32, _ token: Int) -> String {
      "app.commandAck.\(responseFD).\(token)"
    }
    /// Watchdog for a socket-backed confirmation dialog left open, so its fd
    /// times out instead of lingering until the user acts.
    static let deeplinkConfirmationTimeout = "app.deeplinkConfirmationTimeout"
  }
}

/// Default seconds the app holds a socket connection open waiting for a
/// command to complete before draining it with a timeout error. Overridden
/// per command by the `timeout` deeplink query item the CLI embeds.
nonisolated let defaultCommandTimeoutSeconds = 180

/// A repository's scripts together with the repository they were read from. They travel
/// as one value because the read lands after the selection may have moved, and scripts
/// attributed to the wrong repository would run its command in this worktree's shell.
struct LoadedRepositoryScripts: Equatable, Sendable {
  let source: RepositorySettingsKeyID
  let scripts: [ScriptDefinition]

  init(source: RepositorySettingsKeyID, scripts: [ScriptDefinition]) {
    self.source = source
    self.scripts = scripts
  }

  init(scripts: [ScriptDefinition], rootURL: URL, host: RemoteHost?) {
    self.init(source: RepositorySettingsKey(rootURL: rootURL, host: host).id, scripts: scripts)
  }
}

@Reducer
struct AppFeature {
  @ObservableState
  struct State: Equatable {
    /// Foreground state, mirrored from the app delegate's activation callbacks.
    /// Gates the periodic refresh tick. Starts `true` so discovery runs during
    /// the launch window before the first `applicationDidBecomeActive` lands —
    /// fail-open, matching the watcher manager's own `isActive` default. A
    /// background launch that never activates therefore keeps polling.
    var isApplicationActive = true
    var agentPresence = AgentPresenceFeature.State()
    /// The agent "next / previous agent" opened last. A finished one leaves
    /// the overview by being looked at, so its place has to be remembered.
    var lastShownAgent: AgentOverview.Item?
    /// The number on the Dock icon: agents that wait or failed.
    var dockAttentionCount = 0
    var repositories: RepositoriesFeature.State
    var settings: SettingsFeature.State
    var commandPalette = CommandPaletteFeature.State()
    /// Terminal-orchestration state. Owns the per-tab feature collection so
    /// tab-bar views scope through `\.terminals` (narrow) instead of the full
    /// app store. Mirrors sidebar's `RepositoriesFeature` ownership pattern.
    var terminals = TerminalsFeature.State()
    /// The selected worktree's repository's open action, read from the map the reducer
    /// resolves off the main actor. Derived, never stored: a stored copy refreshes a disk
    /// read after the selection moves, and opens the previous repository's editor until it
    /// does.
    var openActionSelection: OpenWorktreeAction {
      guard
        let worktreeID = repositories.selectedWorktreeID,
        let repositoryID = repositories.repositoryID(containing: worktreeID)
      else {
        return .finder
      }
      return repositories.openActionByRepositoryID[repositoryID]
        ?? OpenWorktreeAction.unresolvedDefault(
          defaultEditorID: settings.defaultEditorID,
          installed: installedOpenActions
        )
    }
    /// Installed editors in menu order. Resolving this is ~35 synchronous
    /// LaunchServices round-trips, so it is cached here and mirrored into the
    /// child features rather than probed from a menu build.
    var installedOpenActions: [OpenWorktreeAction]
    /// The selected repository's scripts, once its settings have been read. `nil` until
    /// then, which is a different thing from an empty list: empty means the repository
    /// configures no script and callers may fall back to the globals, whereas `nil` means
    /// nobody knows yet and falling back would run a script the user did not ask for.
    /// Read through `repoScripts`, and never store the two apart.
    var loadedRepoScripts: LoadedRepositoryScripts?
    /// The settings key of the selected worktree's repository. `nil` selects nothing.
    var selectedRepositorySettingsKeyID: RepositorySettingsKeyID? {
      guard let worktree = repositories.worktree(for: repositories.selectedWorktreeID) else {
        return nil
      }
      return RepositorySettingsKey(rootURL: worktree.repositoryRootURL, host: worktree.host).id
    }
    /// Whether `repoScripts` is an answer rather than a silence. False while the selected
    /// repository's settings read is in flight, when the list is empty because nobody has
    /// looked yet rather than because the repository configures nothing.
    var hasLoadedRepoScripts: Bool {
      guard let source = selectedRepositorySettingsKeyID else { return true }
      return loadedRepoScripts?.source == source
    }
    var repoScripts: [ScriptDefinition] {
      hasLoadedRepoScripts ? loadedRepoScripts?.scripts ?? [] : []
    }
    /// The settings pane holding the selected worktree's repository scripts. Keyed by
    /// `Repository.ID`: a remote repository's id is branded with its host, and the pane
    /// matches on the id, so a root path would find no repository.
    var selectedRepositoryScriptsSection: SettingsSection? {
      guard
        let worktreeID = repositories.selectedWorktreeID,
        let repositoryID = repositories.repositoryID(containing: worktreeID)
      else {
        return nil
      }
      return .repositoryScripts(repositoryID.rawValue)
    }
    var globalScripts: [ScriptDefinition] = []
    var notificationIndicatorCount: Int = 0
    // Cached aggregate from the terminal manager; flips only on the global
    // any-surface boundary so menu / action gates avoid sidebarItems iteration.
    var hasAnyTerminalSurface: Bool = false
    var lastKnownSystemNotificationsEnabled: Bool
    var lastKnownAppVisibility: AppVisibility
    /// Enabled forge ids at the last settings pass, so a forge flipping off
    /// can tear down its rows. Nil until the first settings change lands.
    var lastKnownEnabledForgeIDs: Set<ForgeID>?
    var lastKnownTerminalHibernationEnabled: Bool
    var lastKnownGlobalHotkey: AppShortcutOverride?
    var pendingDeeplinks: [Deeplink] = []
    /// Links that ask once the dialog on the screen is gone.
    var waitingLinks: [Deeplink] = []
    /// A question of the repositories is on its way to the screen.
    var isOpeningQuestion = false
    var isAsking: Bool {
      isOpeningQuestion || deeplinkInputConfirmation != nil || alert != nil || quitQuestion != nil
        || quitAlert != nil
        || repositories.isShowingDialog
    }
    var isDeeplinkReferenceRequested = false
    /// Cached projection of every primitive the menu-bar `WorktreeCommands`
    /// body reads. The menu observes ONE Equatable field instead of pulling
    /// `\.repositories` / `\.settings` (whole-substate) observation through
    /// `_modify`, which previously made every per-row mutation rebuild the
    /// system menu and drop hover state (#289).
    var worktreeMenuSnapshot: WorktreeMenuSnapshot = .init()
    @Presents var alert: AlertState<Alert>?
    @Presents var quitQuestion: QuitQuestion?
    /// The same question in a system alert, where another dialog is open.
    var quitAlert: QuitQuestion?
    /// Set once quitting was decided.
    var quit: Quit?
    @Presents var deeplinkInputConfirmation: DeeplinkInputConfirmationFeature.State?
    /// CLI socket commands whose ack is deferred until the operation is
    /// observably complete, keyed by the open client fd. A watchdog drains each
    /// on timeout so the fd never leaks.
    var pendingCommandAcks: IdentifiedArrayOf<PendingCommandAck> = []
    /// Monotonic generation stamped on each pending ack so a stale watchdog can
    /// never drain a different ack that recycled the same client fd number.
    var commandAckGeneration: Int = 0
    /// Monotonic generation stamped on each socket-backed confirmation so a stale
    /// timeout action can't fire against a dialog that recycled the same fd.
    var confirmationGeneration: Int = 0

    init(
      repositories: RepositoriesFeature.State = .init(),
      settings: SettingsFeature.State = .init()
    ) {
      // Reuse the child's sweep. Every lookup is a synchronous LaunchServices
      // round-trip, so the app must pay for exactly one sweep before the first
      // frame. It has to stay synchronous: the menu must never offer an editor
      // that isn't installed, and `.appLaunched`'s re-sweep lands 250 ms later.
      var repositories = repositories
      let installed = settings.installedOpenActions
      repositories.installedOpenActions = installed
      installedOpenActions = installed
      self.repositories = repositories
      self.settings = settings
      lastKnownSystemNotificationsEnabled = settings.systemNotificationsEnabled
      lastKnownAppVisibility = settings.appVisibility
      lastKnownTerminalHibernationEnabled = settings.terminalHibernationEnabled
      lastKnownGlobalHotkey = settings.globalToggleVisibilityHotkey
      // Seed from settings so `state.allScripts` doesn't start empty before the
      // first `settingsChanged` delegate fires. Globals aren't worktree-scoped,
      // so deselection (line below in `selectedWorktreeChanged(nil)`)
      // intentionally does not clear them.
      globalScripts = settings.globalScripts
      // Warm the cache so the first state mutation doesn't churn the snapshot
      // and trip every TestStore expectation that omits a state-change closure.
      worktreeMenuSnapshot = computeWorktreeMenuSnapshot()
    }

    /// Repo scripts followed by global scripts; repo wins on ID collisions.
    var allScripts: [ScriptDefinition] {
      .merged(repo: repoScripts, global: globalScripts)
    }

    /// Canonical script for `id` honoring "repo wins on collision". Returns
    /// `nil` if the script was deleted between palette / view binding and dispatch.
    func resolveScript(id: UUID) -> ScriptDefinition? {
      allScripts.first { $0.id == id }
    }

    /// The script that the primary toolbar button should run.
    var primaryScript: ScriptDefinition? {
      allScripts.primaryScript
    }

    /// The selected worktree, unless the person chose in the menu of another one.
    func selectedWorktree(shownIn worktreeID: Worktree.ID?) -> Worktree? {
      guard worktreeID == nil || worktreeID == repositories.selectedWorktreeID else { return nil }
      return repositories.worktree(for: repositories.selectedWorktreeID)
    }

    /// Running script IDs for the currently selected worktree. Sourced from
    /// the cached slice so an agent storm on the focused row doesn't pull
    /// observation through `sidebarItems[id:]`.
    var runningScriptIDs: Set<UUID> {
      Set(repositories.selectedWorktreeSlice?.runningScripts.ids ?? [])
    }

    /// Whether any script is currently running in the selected worktree.
    var hasRunningScript: Bool { !runningScriptIDs.isEmpty }
  }

  /// A CLI socket command whose response is held open until the operation
  /// completes. `id` is the open client fd (unique while the connection lives).
  struct PendingCommandAck: Equatable, Sendable, Identifiable {
    var id: Int32 { responseFD }
    let responseFD: Int32
    /// Generation stamp; the watchdog only drains when it still matches.
    let token: Int
    var match: CompletionMatch
  }

  /// What a deferred ack is waiting for, with the key that correlates the
  /// completion signal back to the originating command.
  enum CompletionMatch: Equatable, Sendable {
    /// tab new: resolves when the worktree's new tab projection carries `tabID`.
    case tabInWorktree(worktreeID: Worktree.ID, tabID: UUID)
    /// surface split: resolves when the worktree's tab projection lists `surfaceID`.
    case surfaceSplit(worktreeID: Worktree.ID, surfaceID: UUID)
    /// repo worktree-new: `pendingID` (supplied by the deeplink so it flows back
    /// through the creation stream) correlates the exact creation even when
    /// several run concurrently in one repo; `worktreeID` is nil until that
    /// worktree is created, then its first tab resolves the ack.
    case worktreeNew(pendingID: Worktree.ID, worktreeID: Worktree.ID?)
    /// tab close.
    case tabRemoved(worktreeID: Worktree.ID, tabID: TabID)
    /// tab rename: resolves when the manager reports whether the title applied.
    case tabRenamed(worktreeID: Worktree.ID, tabID: TabID)
    case tabInputSent(requestID: Int)
    /// surface close (scoped by worktree so a duplicate id elsewhere can't cross-resolve).
    case surfaceClosed(worktreeID: Worktree.ID, surfaceID: UUID)
    /// worktree delete (git worktree removed).
    case worktreeRemoved(worktreeID: Worktree.ID)
    /// worktree archive (moved to the archived bucket, after any archive script).
    case worktreeArchived(worktreeID: Worktree.ID)
    /// folder-repository delete (the folder is removed from Supacode / disk).
    case folderRemoved(repositoryID: Repository.ID)
  }

  enum Action {
    case agentPresence(AgentPresenceFeature.Action)
    case terminals(TerminalsFeature.Action)
    case applicationDidBecomeActive
    case applicationDidResignActive
    case appLaunched
    /// Backstop discovery tick from the launch-owned poll, skipped while the
    /// app is backgrounded.
    case periodicRefreshTick
    case repositories(RepositoriesFeature.Action)
    case refreshWorktreesRequested
    case settings(SettingsFeature.Action)
    case commandPalette(CommandPaletteFeature.Action)
    /// The usual editor of a repository; opens nothing.
    case openActionSelectionChanged(OpenWorktreeAction, repositoryID: Repository.ID)
    /// Re-sweep LaunchServices. Activation is not enough on its own: an editor can be
    /// installed from a Supacode terminal (`brew install --cask …`), which never takes
    /// the app inactive, so the periodic refresh asks for one too.
    case refreshInstalledOpenActions
    case installedOpenActionsResolved([OpenWorktreeAction])
    /// Carries the settings key it was read from, so `repoScripts` and the repository
    /// they belong to are always written together.
    case worktreeSettingsLoaded(
      RepositorySettings,
      worktreeID: Worktree.ID,
      source: RepositorySettingsKeyID
    )
    case openSelectedWorktree
    case revealInFinder
    case openWorktree(OpenWorktreeAction)
    case openWorktreeFailed(OpenActionError)
    case openFile(URL, with: OpenWorktreeAction?)
    /// A File Explorer file was double-clicked: run the open-file script, else the system app.
    case openFileFromExplorer(URL)
    case requestQuit
    case requestTerminateAllTerminalSessions
    case newTerminal
    case renameSelectedTerminalTab
    case toggleWindowModeForFocusedPane
    case toggleSplitZoom
    case equalizeSplits
    case focusSplit(TerminalSplitMenuDirection)
    case selectTerminalTabAtIndex(Int)
    case selectNextTerminalTab
    case selectPreviousTerminalTab
    case splitTerminal(TerminalSplitMenuDirection)
    case jumpToLatestUnread
    case menuBarWorktreeSelected(worktreeID: Worktree.ID)
    case markAllNotificationsRead
    case runScript
    /// A menu or list names the worktree it was `shownIn`; it does nothing once another one is selected.
    case runNamedScript(ScriptDefinition, shownIn: Worktree.ID? = nil)
    case manageRepositoryScripts
    case stopScript(ScriptDefinition.ID, shownIn: Worktree.ID? = nil)
    /// Stops every running script, of any kind.
    case stopRunScripts(shownIn: Worktree.ID? = nil)
    case closeTab
    case closeSurface
    case startSearch
    case searchSelection
    case navigateSearchNext
    case navigateSearchPrevious
    case systemNotificationsPermissionFailed(errorMessage: String?)
    case agentAlertDue(AgentPresenceFeature.PresenceKey, ActivityStatus, question: String?)
    case agentMessageDue(Worktree.ID, surfaceID: UUID, body: String)
    case deeplinkReceived(URL, source: ActionSource = .urlScheme, responseFD: Int32? = nil)
    case deeplink(
      Deeplink, source: ActionSource = .urlScheme, responseFD: Int32? = nil,
      timeoutSeconds: Int = defaultCommandTimeoutSeconds)
    case commandAckTimedOut(responseFD: Int32, token: Int)
    case deeplinkConfirmationTimedOut(responseFD: Int32, token: Int)
    case deeplinkReferenceOpened
    case settingsRelocationDidNotFinish(problems: [String])
    case settingsStoreUnreadable
    case alert(PresentationAction<Alert>)
    case quitQuestion(PresentationAction<QuitQuestion.Answer>)
    case quitAlertAnswered(QuitQuestion.Answer?)
    case quitNow
    case quitDidNotHappen
    case deeplinkInputConfirmation(PresentationAction<DeeplinkInputConfirmationFeature.Action>)
    case terminalEvent(TerminalClient.Event)
  }

  enum Alert: Equatable {
    case dismiss
  }

  @Dependency(AppLifecycleClient.self) var appLifecycleClient
  @Dependency(ContentRuntime.self) private var contentRuntime
  @Dependency(DeeplinkClient.self) var deeplinkClient
  @Dependency(RepositoryPersistenceClient.self) private var repositoryPersistence
  @Dependency(WorkspaceClient.self) private var workspaceClient
  @Dependency(\.openActionAvailability) private var openActionAvailability
  @Dependency(NotificationSoundClient.self) var notificationSoundClient
  @Dependency(SystemNotificationClient.self) var systemNotificationClient
  @Dependency(TerminalClient.self) var terminalClient
  @Dependency(WorktreeInfoWatcherClient.self) private var worktreeInfoWatcher
  @Dependency(\.continuousClock) var clock

  var body: some Reducer<State, Action> {
    let core = Reduce<State, Action> { state, action in
      switch action {
      case .applicationDidBecomeActive:
        state.isApplicationActive = true
        return .merge(
          refreshInstalledOpenActionsEffect(current: state.installedOpenActions),
          // A `supacode.json` can be edited out of band while the app is away, and
          // the roster refresh may be minutes off, so pick that up on activate too.
          .send(.repositories(.resolveOpenActions)),
          // Catch up on worktrees a sibling session created / removed (a raw
          // `git worktree add`) while the app was away.
          .send(.repositories(.refreshWorktrees)),
          // Freshen the files inspector after external edits made while
          // the app was inactive (Finder, editors).
          .send(.repositories(.fileExplorer(.applicationBecameActive))),
          // Re-probe agent integrations on activation so the sidebar
          // card reflects external installs (e.g. `claude install`)
          // for users who keep the app open across days.
          .send(.settings(.refreshAgentIntegrationStates)),
          // Resume background git polling only while foreground-active so an
          // idle / backgrounded app stays quiet.
          .run { _ in await worktreeInfoWatcher.send(.setActive(true)) }
        )

      case .applicationDidResignActive:
        state.isApplicationActive = false
        // Grids queue no save of their own and titles wait longer, so pick them
        // up here for a force-quit / crash before `applicationWillTerminate` fires.
        return .merge(
          .run { _ in await worktreeInfoWatcher.send(.setActive(false)) },
          .run { _ in await terminalClient.markLayoutsDirty(nil) }
        )

      case .periodicRefreshTick:
        // Skipped while the app is in the background so an idle app stays
        // quiet; activation runs the same refresh immediately, so nothing is
        // deferred longer than the trip back to the foreground.
        guard state.isApplicationActive else { return .none }
        // Worktree discovery stays ungated so externally created / removed
        // worktrees still sync; the setting gates status polling (line counts,
        // branch, PR, remote SSH) in the watcher.
        return .merge(
          .send(.repositories(.refreshWorktrees)),
          .send(.refreshInstalledOpenActions)
        )

      case .appLaunched:
        // A chord restored from disk fires no settingsChanged delta, so register it once here.
        let startupHotkey = state.settings.globalToggleVisibilityHotkey
        return .merge(
          refreshInstalledOpenActionsEffect(current: state.installedOpenActions),
          .send(.repositories(.task)),
          .send(.settings(.task)),
          .send(.terminals(.task)),
          .run { @MainActor send in
            guard startupHotkey != nil else { return }
            if !appLifecycleClient.updateGlobalHotkey(startupHotkey) {
              await send(.settings(.setGlobalHotkeyRegistrationFailed(true)))
            }
          },
          .run { _ in
            await MainActor.run {
              NSApplication.shared.dockTile.badgeLabel = nil
            }
          },
          // Discovery backstop for worktrees created outside the app. Owned by
          // the launch effect rather than started / cancelled on activation:
          // an app-lifetime task can't be left stopped by a missed lifecycle
          // edge, and `.periodicRefreshTick` skips itself while backgrounded.
          .run { [clock] send in
            while !Task.isCancelled {
              try? await clock.sleep(for: .seconds(30))
              guard !Task.isCancelled else { return }
              await send(.periodicRefreshTick)
            }
          }
          .cancellable(id: CancelID.periodicRefresh, cancelInFlight: true),
          .run { send in
            for await event in await terminalClient.events() {
              await send(.terminalEvent(event))
            }
          },
          .run { send in
            for await event in await worktreeInfoWatcher.events() {
              await send(.repositories(.worktreeInfoEvent(event)))
            }
          },
          .run { send in
            // Reap crash / force-quit orphans, then resurrect agent badges
            // from embedded records. Races with `.task` under `.merge`; the
            // `repositoriesChanged` handler drains layout-seeded surfaces if restore wins.
            @Dependency(\.defaultAppStorage) var defaults
            switch LayoutsFile.readPersisted(from: defaults) {
            case .file(let layouts):
              let staged = AgentPresenceFeature.stageRestore(from: layouts)
              await terminalClient.reapOrphanSessions(layouts.allKnownSurfaceIDs)
              await send(.agentPresence(.restoreFromSnapshot(staged: staged)))
            case .absent:
              // A fresh start owns nothing; stray supa-* sessions are orphans.
              await terminalClient.reapOrphanSessions([])
            case .unreadable:
              // Never destroy on no signal: an unreadable store must not
              // masquerade as empty, or the sweep would kill every detached
              // session. Skip this launch; the next successful read reaps.
              break
            }
          }
        )

      case .agentPresence(.delegate(.surfacesChanged(let surfaces))):
        // Persist on every presence delta so a crash mid-session doesn't lose
        // the most recent agent state. The manager coalesces the writes and
        // skips worktrees the user hasn't opened yet.
        return .merge(
          agentPresenceFanOutEffect(surfaces: surfaces, state: state),
          imagePasteAgentFanOutEffect(surfaces: surfaces, state: state),
          .run { _ in await terminalClient.markLayoutsDirty(surfaces) }
        )

      case .agentPresence:
        return .none

      case .refreshWorktreesRequested:
        return .merge(
          .send(.repositories(.refreshWorktrees)),
          .run { _ in
            await worktreeInfoWatcher.send(.refresh)
          }
        )

      case .repositories(.delegate(.selectedWorktreeChanged(let worktree))):
        let lastFocusedWorktreeID = worktree?.id
        guard let worktree else {
          state.loadedRepoScripts = nil
          // Selecting the archived list must NOT overwrite the last
          // focused live worktree — preserve `focusedWorktreeID` so
          // returning from archives restores the prior row.
          if !state.repositories.isShowingArchivedWorktrees {
            state.repositories.$sidebar.withLock { sidebar in
              sidebar.focusedWorktreeID = lastFocusedWorktreeID
            }
          }
          return .merge(
            Self.terminalSelectionEffect(current: state.terminals.selectedWorktreeID, next: nil),
            .run { @MainActor _ in
              try Task.checkCancellation()
              terminalClient.send(.setSelectedWorktreeID(nil))
            }
            .cancellable(id: CancelID.terminalSelection, cancelInFlight: true),
            .run { _ in
              await worktreeInfoWatcher.send(.setSelectedWorktreeID(nil))
            }
          )
        }
        let rootURL = worktree.repositoryRootURL
        let host = worktree.host
        let worktreeID = worktree.id
        // Drop the previous repository's scripts, keeping them across worktrees of the
        // same repository so arrow-keying inside one never flickers. `repoScripts`
        // checks the source too, so this frees them rather than guarding them.
        let key = RepositorySettingsKey(rootURL: rootURL, host: host)
        if state.loadedRepoScripts?.source != key.id {
          state.loadedRepoScripts = nil
        }
        state.repositories.$sidebar.withLock { sidebar in
          sidebar.focusedWorktreeID = lastFocusedWorktreeID
        }
        // `shouldFocusTerminal` may already be armed before this delegate fires
        // (launch restore, or a sidebar selection that requested focus first),
        // so read it here and drive focus through the activation command: the
        // content host is created after the view appears, so view-level
        // auto-focus races host creation and loses. The flag itself is consumed
        // by the detail view on appear.
        let wantsFocus = state.repositories.sidebarItems[id: worktree.id]?.shouldFocusTerminal == true
        return .merge(
          Self.terminalSelectionEffect(current: state.terminals.selectedWorktreeID, next: worktreeID),
          .run { @MainActor _ in
            try Task.checkCancellation()
            // These synchronous main-actor commands must stay together: the
            // destination is selected before its host is activated or focused.
            terminalClient.send(.setSelectedWorktreeID(worktree.id))
            // Selection wires up the host and focuses whatever is already open.
            // It never opens a terminal: a worktree with an empty layout shows
            // the "Press ⌘T" hint until the user asks for one. The bootstrap
            // tab for a brand-new worktree comes from `worktreeCreated` below.
            terminalClient.send(.activateWorktree(worktree, focusing: wantsFocus))
          }
          .cancellable(id: CancelID.terminalSelection, cancelInFlight: true),
          .run { _ in
            await worktreeInfoWatcher.send(.setSelectedWorktreeID(worktree.id))
          },
          Self.loadWorktreeSettingsEffect(key: key, worktreeID: worktreeID)
        )

      case .repositories(.delegate(.worktreeCreated(let worktree))):
        let shouldRunSetupScript =
          state.repositories.sidebarItems[id: worktree.id]?.lifecycle == .pending
        // Selection no longer bootstraps a tab, so this is the only creator for
        // a brand-new worktree and has to carry the focus intent that the
        // creation armed. A background creation leaves the flag clear, so the
        // new tab is made without stealing focus.
        let wantsFocus = state.repositories.sidebarItems[id: worktree.id]?.shouldFocusTerminal == true
        return .run { _ in
          await terminalClient.send(
            .ensureInitialTab(
              worktree,
              runSetupScriptIfNew: shouldRunSetupScript,
              focusing: wantsFocus
            )
          )
        }

      case .repositories(.delegate(.repositoriesChanged(let repositories))):
        RepositoriesFeature.syncSidebar(&state.repositories)
        let archivedIDs = state.repositories.archivedWorktreeIDSet
        let allowed = Set(
          state.repositories.sidebarItems
            .filter { item in
              !archivedIDs.contains(item.id) || item.lifecycle == .deletingScript
            }
            .map(\.id)
        )
        let recencyIDs = CommandPaletteFeature.recencyRetentionIDs(
          from: repositories,
          scripts: state.allScripts
        )
        let worktrees = state.repositories.worktreesForInfoWatcher()
        var effects: [Effect<Action>] = []
        effects.append(contentsOf: [
          .send(
            .settings(
              .repositoriesChanged(
                Self.settingsRepositorySummaries(
                  repositories: repositories,
                  sidebar: state.repositories.sidebar
                )
              )
            )
          ),
          .send(.commandPalette(.pruneRecency(recencyIDs))),
          .run { _ in
            await worktreeInfoWatcher.send(.setWorktrees(worktrees))
          },
        ])
        // Don't prune terminal state while remote repos are still resolving:
        // their placeholders have no rows yet, so pruning would delete restored
        // remote layouts and kill their zmx sessions before resolution lands.
        if state.repositories.resolvingRemoteRepositoryIDs.isEmpty {
          // Failed/loading repos have no worktree rows yet, so shield their restored zmx sessions from prune.
          // Environment-blocked git repos are suppressed with no rows either, so shield them too: a transient
          // license/tools gate must not tear down their live terminal layouts.
          let protectedRepositoryIDs = Set(state.repositories.loadFailuresByID.keys)
            .union(state.repositories.environmentBlockedRepositoryIDs)
          effects.append(
            .run { [allowed, protectedRepositoryIDs] _ in
              await terminalClient.send(
                .prune(keeping: allowed, protectingRepositoryIDs: protectedRepositoryIDs)
              )
            }
          )
        }
        // Drain layout-seeded surfaces (including any that piled up from prior
        // reconciles before this delegate fired) so restored presence records
        // light up rows born on this tick.
        let pendingRehydrate = state.repositories.pendingAgentRehydrateSurfaces
        state.repositories.pendingAgentRehydrateSurfaces.removeAll()
        let rehydrate = pendingRehydrate.intersection(state.agentPresence.bySurface.keys)
        if !rehydrate.isEmpty {
          effects.append(
            .merge(
              agentPresenceFanOutEffect(surfaces: rehydrate, state: state),
              imagePasteAgentFanOutEffect(surfaces: rehydrate, state: state)
            )
          )
        }
        if !state.pendingDeeplinks.isEmpty {
          let pending = state.pendingDeeplinks
          state.pendingDeeplinks.removeAll()
          for deeplink in pending {
            effects.append(.send(.deeplink(deeplink)))
          }
        }
        return .merge(effects)

      // A new name writes the shared sidebar state without firing
      // `repositoriesChanged`, so re-send the settings summaries here. `core`
      // runs before the child reducer applies it, hence the explicit title.
      case .repositories(.commitRename(let text, let target)):
        guard let (repositoryID, title) = state.repositories.title(typed: text, for: target) else { return .none }
        // Settings do not show the names of worktrees.
        if case .worktree = target, state.repositories.repositories[id: repositoryID]?.isGitRepository != false {
          return .none
        }
        let color = state.repositories.repositories[id: repositoryID].flatMap {
          state.repositories.sidebar.customColor(for: $0)
        }
        return .send(
          .settings(
            .repositoriesChanged(
              Self.settingsRepositorySummaries(
                repositories: state.repositories.repositories,
                sidebar: state.repositories.sidebar,
                overriding: [repositoryID], title: { _ in title }, color: color
              )
            )
          )
        )

      // Folder (non-git) repos are renamed through the worktree-appearance
      // path: their title lives on the synthetic folder-worktree item. Same
      // re-send as above, gated to folders so git worktree renames (never
      // shown in settings) stay cheap.
      case .repositories(.setWorktreeAppearance(_, let repositoryID, let title, let color)):
        guard state.repositories.repositories[id: repositoryID]?.isGitRepository == false
        else { return .none }
        return .send(
          .settings(
            .repositoriesChanged(
              Self.settingsRepositorySummaries(
                repositories: state.repositories.repositories,
                sidebar: state.repositories.sidebar,
                overriding: [repositoryID], title: { _ in title }, color: color
              )
            )
          )
        )

      // Settings show the colours of repositories and folders too.
      case .repositories(.setColor(let color, let worktrees, let repositoryID)):
        let repositories = state.repositories.repositories
        let folderIDs = worktrees.map(\.repositoryID).filter { repositories[id: $0]?.isGitRepository == false }
        let changedIDs = Set(folderIDs + [repositoryID].compactMap(\.self))
        guard !changedIDs.isEmpty else { return .none }
        let sidebar = state.repositories.sidebar
        return .send(
          .settings(
            .repositoriesChanged(
              Self.settingsRepositorySummaries(
                repositories: repositories,
                sidebar: sidebar,
                overriding: changedIDs, title: { sidebar.customTitle(for: $0) }, color: color
              )
            )
          )
        )

      case .repositories(.delegate(.openWorktreeInApp(let worktreeID, let action))):
        guard let worktree = state.repositories.worktree(for: worktreeID) else {
          appLogger.warning("openWorktreeInApp: worktree \(worktreeID) not found, ignoring.")
          return .none
        }
        return openWorktreeEffect(worktree: worktree, action: action, source: .contextMenu, state: state)

      case .repositories(.delegate(.runScript(let worktreeID))):
        return runPrimaryScriptEffect(worktreeID: worktreeID, state: state)

      case .repositories(.delegate(.openRepositorySettings(let repositoryID))):
        guard let repository = state.repositories.repositories[id: repositoryID] else {
          return .none
        }
        // Folders don't expose the general `.repository` page (no
        // branches, worktree config, etc.) — route them straight to
        // the scripts page which is the only settings surface that
        // applies to them.
        let section: SettingsSection =
          repository.isGitRepository ? .repository(repositoryID.rawValue) : .repositoryScripts(repositoryID.rawValue)
        return .send(.settings(.setSelection(section)))

      case .repositories(.delegate(.runBlockingScript(let worktree, _, let kind, let script, let focusing))):
        // Defense-in-depth against a future emitter forgetting the pre-screen.
        if worktree.isMissing {
          appLogger.info("Skipping \(kind) blocking script on missing worktree \(worktree.id)")
          return .none
        }
        return .run { _ in
          await terminalClient.send(
            .runBlockingScript(worktree, kind: kind, script: script, focusing: focusing))
        }

      case .repositories(.delegate(.selectTerminalTab(let worktreeID, let tabId))):
        guard let worktree = state.repositories.worktree(for: worktreeID) else { return .none }
        return .run { _ in
          await terminalClient.send(.selectTab(worktree, tabID: tabId))
        }

      case .repositories(.delegate(.openDiff(let worktree, let title, let input))):
        return .run { _ in
          await terminalClient.send(
            .createTabWithInput(worktree, input: input, runSetupScriptIfNew: false, title: title)
          )
        }

      case .settings(.delegate(.shorterArchivePeriodRequested(let period))):
        return .send(.repositories(.shorterArchivePeriodRequested(period)))

      case .repositories(.delegate(.archivePeriodAccepted(let period))):
        return .send(.settings(.archivePeriodAccepted(period)))

      case .settings(.delegate(.settingsChanged(let settings))):
        let shouldCheckSystemNotificationPermission =
          settings.systemNotificationsEnabled && !state.lastKnownSystemNotificationsEnabled
        state.lastKnownSystemNotificationsEnabled = settings.systemNotificationsEnabled
        let hibernationFlipped =
          settings.terminalHibernationEnabled != state.lastKnownTerminalHibernationEnabled
        state.lastKnownTerminalHibernationEnabled = settings.terminalHibernationEnabled
        let visibilityChanged = settings.appVisibility != state.lastKnownAppVisibility
        let previousVisibility = state.lastKnownAppVisibility
        // Surface the main window when the Dock icon comes back, so leaving
        // menu-bar-only mode never strands the user without a window.
        let dockIconReappeared =
          state.lastKnownAppVisibility.hidesDockIcon && !settings.appVisibility.hidesDockIcon
        state.lastKnownAppVisibility = settings.appVisibility
        let newGlobalHotkey = settings.globalToggleVisibilityHotkey
        let globalHotkeyChanged = newGlobalHotkey != state.lastKnownGlobalHotkey
        state.lastKnownGlobalHotkey = newGlobalHotkey
        // Compare IDs as a set: name/command edits and pure reorders should not re-prune recency.
        let globalScriptIDsChanged = Set(state.globalScripts.map(\.id)) != Set(settings.globalScripts.map(\.id))
        state.globalScripts = settings.globalScripts
        // The shared availability machine and the watcher gate every forge's
        // refreshes, so they follow the union of enabled forges; a forge that
        // flips off gets its rows torn down individually.
        let enabledForgeIDs = Set(ForgeRegistry.enabledForgeIDs(in: settings))
        let anyForgeIntegrationEnabled = !enabledForgeIDs.isEmpty
        let disabledForgeIDs = state.lastKnownEnabledForgeIDs?.subtracting(enabledForgeIDs) ?? []
        state.lastKnownEnabledForgeIDs = enabledForgeIDs
        // Registry order keeps multi-forge teardown dispatch deterministic.
        var forgeTeardownEffects: [Effect<Action>] = []
        for forgeID in ForgeRegistry.registeredForgeIDs {
          guard disabledForgeIDs.contains(forgeID) else { continue }
          forgeTeardownEffects.append(.send(.repositories(.forgeIntegrationDisabled(forgeID))))
        }
        var effects: [Effect<Action>] = [
          .send(.repositories(.setGithubIntegrationEnabled(anyForgeIntegrationEnabled))),
          .merge(forgeTeardownEffects),
          .send(.repositories(.setMergedWorktreeAction(settings.mergedWorktreeAction))),
          .send(.repositories(.setShowAgentsThatNeedYouAtTop(settings.showAgentsThatNeedYouAtTop))),
          // The global default editor feeds every repo's resolved open action, and the
          // selected worktree's own open action resolves against it too.
          .send(.repositories(.openActionSettingsChanged)),
          .send(
            .repositories(.setAutoDeleteArchivedWorktreesAfterDays(settings.autoDeleteArchivedWorktreesAfterDays))
          ),
          .run { _ in
            await terminalClient.send(.setNotificationsEnabled(settings.inAppNotificationsEnabled))
          },
        ]
        if let selectedWorktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID) {
          effects.append(
            Self.loadWorktreeSettingsEffect(
              key: RepositorySettingsKey(
                rootURL: selectedWorktree.repositoryRootURL,
                host: selectedWorktree.host
              ),
              worktreeID: selectedWorktree.id
            )
          )
        }
        effects += [
          .run { _ in
            await worktreeInfoWatcher.send(
              .setPullRequestTrackingEnabled(anyForgeIntegrationEnabled)
            )
          },
          .run { _ in
            await worktreeInfoWatcher.send(
              .setAutomaticRefreshEnabled(settings.automaticRepositoryRefreshEnabled)
            )
          },
          .run { send in
            guard shouldCheckSystemNotificationPermission else { return }
            let status = await systemNotificationClient.authorizationStatus()
            switch status {
            case .authorized:
              return
            case .notDetermined:
              let result = await systemNotificationClient.requestAuthorization()
              if !result.granted {
                await send(
                  .systemNotificationsPermissionFailed(errorMessage: result.errorMessage)
                )
              }
            case .denied:
              await send(.systemNotificationsPermissionFailed(errorMessage: "Authorization status is denied."))
            }
          },
        ]
        if visibilityChanged {
          effects.append(
            .run { @MainActor send in
              // The status item is already gone by now (the `MenuBarExtra`
              // binding reads the new value on the same scene pass), so a
              // refused policy switch would leave no surface at all. Fall back
              // to the previous mode, which puts one of them back.
              guard appLifecycleClient.applyVisibility(settings.appVisibility) else {
                await send(.settings(.setAppVisibility(previousVisibility)))
                return
              }
              if dockIconReappeared {
                _ = appLifecycleClient.surfaceMainWindow()
              }
            }
          )
        }
        if globalHotkeyChanged {
          effects.append(
            .run { @MainActor send in
              let succeeded = appLifecycleClient.updateGlobalHotkey(newGlobalHotkey)
              await send(.settings(.setGlobalHotkeyRegistrationFailed(newGlobalHotkey != nil && !succeeded)))
            }
          )
        }
        if globalScriptIDsChanged {
          effects.append(pruneScriptRecencyEffect(state: state))
        }
        if hibernationFlipped {
          let enabled = settings.terminalHibernationEnabled
          effects.append(
            .run { _ in await terminalClient.send(.setTerminalHibernationEnabled(enabled)) }
          )
        }
        return .merge(effects)

      case .openActionSelectionChanged(let action, let repositoryID):
        guard let repository = state.repositories.repositories[id: repositoryID] else {
          appLogger.warning("openActionSelectionChanged: repository not found, skipping persistence.")
          return .none
        }
        let rootURL = repository.rootURL
        // Read the file before writing it back: `save` encodes the whole struct, and the
        // cached reference can be a disk read old, so mutating it would drop whatever the
        // file gained out of band.
        var settings = RepositorySettingsKey(rootURL: rootURL, host: repository.host).currentSettings()
        settings.openActionID = action.settingsID
        @Shared(.repositorySettings(rootURL, host: repository.host)) var repositorySettings
        $repositorySettings.withLock { $0 = settings }
        return .send(.repositories(.openActionSettingsChanged))

      case .refreshInstalledOpenActions:
        return refreshInstalledOpenActionsEffect(current: state.installedOpenActions)

      case .installedOpenActionsResolved(let installed):
        state.installedOpenActions = installed
        state.settings.installedOpenActions = installed
        return .send(.repositories(.setInstalledOpenActions(installed)))

      case .openSelectedWorktree:
        return .send(
          .openWorktree(
            OpenWorktreeAction.availableSelection(
              state.openActionSelection,
              installed: state.installedOpenActions
            )
          )
        )

      case .revealInFinder:
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID) else {
          appLogger.warning("revealInFinder: selected worktree not found, ignoring.")
          return .none
        }
        return openWorktreeEffect(worktree: worktree, action: .finder, source: .revealInFinder, state: state)

      case .openWorktree(let action):
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID) else {
          appLogger.warning("openWorktree: selected worktree not found, ignoring.")
          return .none
        }
        return openWorktreeEffect(worktree: worktree, action: action, source: .toolbar, state: state)

      case .openFile(let fileURL, let explicitAction):
        // An explicit pick comes from the Open With submenu; the default open
        // resolves like the toolbar does, so the menu label and the launched
        // app can't disagree when the stored editor isn't installed.
        let action =
          explicitAction
          ?? OpenWorktreeAction.availableSelection(
            state.openActionSelection,
            installed: state.installedOpenActions
          )
        return .run { @MainActor send in
          guard let error = await workspaceClient.openFile(fileURL, action) else { return }
          send(.openWorktreeFailed(error))
        }

      case .openFileFromExplorer(let fileURL):
        // No script (or no/remote worktree): open with the system default app.
        let openWithDefaultApp = Effect<Action>.run { @MainActor send in
          guard let error = await workspaceClient.openFile(fileURL, nil) else { return }
          send(.openWorktreeFailed(error))
        }
        // Explorer is local-only; the host guard keeps a script off a remote path defensively.
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID),
          worktree.host == nil
        else { return openWithDefaultApp }
        let script = resolveOpenFileScript(in: worktree)
        guard !script.isEmpty else { return openWithDefaultApp }
        let input = Self.openFileCommandInput(script: script, fileURL: fileURL)
        return .run { _ in await terminalClient.send(.openFileWithScript(worktree, input: input)) }

      case .openWorktreeFailed(let error):
        state.alert = AlertState {
          TextState(error.title)
        } actions: {
          ButtonState(role: .cancel, action: .dismiss) {
            TextState("OK")
          }
        } message: {
          TextState(error.message)
        }
        return .none

      case .newTerminal:
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID),
          !worktree.isMissing
        else {
          return .none
        }
        let shouldRunSetupScript =
          state.repositories.sidebarItems[id: worktree.id]?.lifecycle == .pending
        return .run { _ in
          await terminalClient.send(.createTab(worktree, runSetupScriptIfNew: shouldRunSetupScript))
        }

      case .renameSelectedTerminalTab:
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID),
          let tabID = terminalClient.selectedTabID(worktree.id)
        else {
          return .none
        }
        return .run { _ in
          await terminalClient.send(.beginTabRename(worktree, tabID: tabID))
        }

      case .selectTerminalTabAtIndex(let tabNumber):
        // Works regardless of first responder (menu key-equivalent), so ⌘-number
        // switches tabs even when the sidebar holds focus. The index is clamped to
        // the last tab inside the terminal state.
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID) else {
          return .none
        }
        return .run { _ in
          await terminalClient.send(.selectTabAtIndex(worktree, index: tabNumber))
        }

      case .selectNextTerminalTab:
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID) else {
          return .none
        }
        return .run { _ in
          await terminalClient.send(.selectRelativeTab(worktree, forward: true))
        }

      case .selectPreviousTerminalTab:
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID) else {
          return .none
        }
        return .run { _ in
          await terminalClient.send(.selectRelativeTab(worktree, forward: false))
        }

      case .splitTerminal(let direction):
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID),
          !worktree.isMissing
        else {
          return .none
        }
        return .run { _ in
          await terminalClient.send(.splitFocusedPane(worktree, direction: direction))
        }

      case .toggleWindowModeForFocusedPane:
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID) else {
          return .none
        }
        return .run { _ in
          await terminalClient.send(.toggleWindowModeForFocusedPane(worktree))
        }

      case .toggleSplitZoom:
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID) else {
          return .none
        }
        return .run { _ in
          await terminalClient.send(.toggleSplitZoom(worktree))
        }

      case .equalizeSplits:
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID) else {
          return .none
        }
        return .run { _ in
          await terminalClient.send(.equalizeSplits(worktree))
        }

      case .focusSplit(let direction):
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID) else {
          return .none
        }
        return .run { _ in
          await terminalClient.send(.focusSplit(worktree, direction: direction))
        }

      case .runScript:
        // An empty `repoScripts` means "this repository configures no run script" only
        // once its settings have landed, and they land a disk read after the selection
        // moves. Acting on it before then falls through to the global run script, which
        // is not the one the user asked for.
        guard state.hasLoadedRepoScripts else { return .none }
        // Find the selected or primary script and run it.
        guard let definition = state.primaryScript else {
          guard let section = state.selectedRepositoryScriptsSection else { return .none }
          // Globals-only setup → land on the global pane the user actually configured.
          if state.repoScripts.isEmpty, !state.globalScripts.isEmpty {
            return .send(.settings(.setSelection(.scripts)))
          }
          return .send(.settings(.setSelection(section)))
        }
        return .send(.runNamedScript(definition))

      case .manageRepositoryScripts:
        guard let section = state.selectedRepositoryScriptsSection else { return .none }
        return .send(.settings(.setSelection(section)))

      case .runNamedScript(let incoming, let shownIn):
        guard let worktree = state.selectedWorktree(shownIn: shownIn),
          !worktree.isMissing
        else {
          return .none
        }
        // Until the repository's scripts land, `resolveScript` sees only the globals, so
        // a global would win an id a repository script is meant to override.
        guard state.hasLoadedRepoScripts else { return .none }
        // Re-resolve so a stale view binding can't bypass repo-wins or run a since-deleted script.
        guard let definition = state.resolveScript(id: incoming.id) else { return .none }
        // Prevent running the same script twice.
        guard !state.runningScriptIDs.contains(definition.id) else { return .none }
        let trimmed = definition.command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
          // Empty-command resolve (only reachable today via the palette's "Configure: …"
          // entry) — route to the right settings pane so the user can finish setup.
          let isGlobal =
            state.globalScripts.contains { $0.id == definition.id }
            && !state.repoScripts.contains { $0.id == definition.id }
          if isGlobal {
            return .send(.settings(.setSelection(.scripts)))
          }
          guard let section = state.selectedRepositoryScriptsSection else { return .none }
          return .send(.settings(.setSelection(section)))
        }
        // The row's `runningScripts` reconciles from the terminal's projection
        // once the script tab is tracked; no optimistic mirror write (#573).
        return .run { _ in
          await terminalClient.send(
            .runBlockingScript(worktree, kind: .script(definition), script: definition.command)
          )
        }

      case .stopScript(let scriptID, let shownIn):
        guard let worktree = state.selectedWorktree(shownIn: shownIn) else {
          return .none
        }
        return .run { _ in
          await terminalClient.send(.stopScript(worktree, definitionID: scriptID))
        }

      case .stopRunScripts(let shownIn):
        guard let worktree = state.selectedWorktree(shownIn: shownIn) else {
          return .none
        }
        let scriptIDs = state.repositories.sidebarItems[id: worktree.id]?.runningScripts.map(\.id) ?? []
        return .run { _ in
          for scriptID in scriptIDs {
            await terminalClient.send(.stopScript(worktree, definitionID: scriptID))
          }
        }

      case .closeTab:
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID) else {
          return .none
        }
        return .run { _ in
          await terminalClient.send(.closeFocusedTab(worktree))
        }

      case .closeSurface:
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID) else {
          return .none
        }
        return .run { _ in
          await terminalClient.send(.closeFocusedSurface(worktree))
        }

      case .startSearch:
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID) else {
          return .none
        }
        return .run { _ in
          await terminalClient.send(.startSearch(worktree))
        }

      case .searchSelection:
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID) else {
          return .none
        }
        return .run { _ in
          await terminalClient.send(.searchSelection(worktree))
        }

      case .navigateSearchNext:
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID) else {
          return .none
        }
        return .run { _ in
          await terminalClient.send(.navigateSearchNext(worktree))
        }

      case .navigateSearchPrevious:
        guard let worktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID) else {
          return .none
        }
        return .run { _ in
          await terminalClient.send(.navigateSearchPrevious(worktree))
        }

      case .settings(.repositorySettings(.delegate(.settingsChanged(let rootURL, let host, let editorChanged)))),
        .settings(.delegate(.repositorySettingsChanged(let rootURL, let host, let editorChanged))):
        // The edited repo's row context menu resolves its open action from the
        // reducer-cached map, so refresh it whichever repo was edited.
        let refreshOpenActionMap: Effect<Action> =
          editorChanged ? .send(.repositories(.openActionSettingsChanged)) : .none
        // Compare the settings keys, not the raw URLs: the key standardizes its root, so
        // two spellings of the same repository (a `/private` prefix, a trailing slash)
        // resolve the same open action while a raw `==` would skip the scripts reload.
        let key = RepositorySettingsKey(rootURL: rootURL, host: host)
        guard let selectedWorktree = state.repositories.worktree(for: state.repositories.selectedWorktreeID),
          key.id == state.selectedRepositorySettingsKeyID
        else {
          return refreshOpenActionMap
        }
        return .merge(
          refreshOpenActionMap,
          Self.loadWorktreeSettingsEffect(key: key, worktreeID: selectedWorktree.id)
        )

      case .worktreeSettingsLoaded(let settings, let worktreeID, let source):
        guard state.repositories.selectedWorktreeID == worktreeID else {
          return .none
        }
        // Only the scripts: the open action is derived from the resolved map.
        state.loadedRepoScripts = LoadedRepositoryScripts(source: source, scripts: settings.scripts)
        return .none

      case .settingsStoreUnreadable:
        // The settings store loaded degraded (a file was present but unreadable),
        // so saves are refused this session to avoid overwriting the real data.
        state.alert = AlertState {
          TextState("Settings couldn't be read")
        } actions: {
          ButtonState(role: .cancel, action: .dismiss) { TextState("OK") }
        } message: {
          TextState(
            """
            Supacode couldn't read your settings this launch, so changes you make now \
            won't be saved until you relaunch. Your existing settings are safe. This is \
            usually a permissions or disk issue; relaunching after it clears will restore \
            normal saving.
            """
          )
        }
        return .none

      case .settingsRelocationDidNotFinish(let problems):
        // The relocation preserves the originals in place on any failure, so this
        // is reassurance plus a concrete next step, not a data-loss warning.
        state.alert = AlertState {
          TextState("Settings move incomplete")
        } actions: {
          ButtonState(role: .cancel, action: .dismiss) { TextState("OK") }
        } message: {
          let detail = problems.isEmpty ? "" : "\n\n" + problems.joined(separator: "\n")
          return TextState(
            """
            Supacode couldn't finish moving your settings to ~/.config/supacode. \
            Your existing settings are safe and untouched in ~/.supacode (and ~/.supacode/.backup).\(detail)

            This is usually low disk space or a permissions issue. Free up space or check \
            permissions on ~/.config/supacode, then relaunch. Supacode will retry automatically.
            """
          )
        }
        return .none

      case .systemNotificationsPermissionFailed(let errorMessage):
        appLogger.warning("macOS blocks notifications: \(errorMessage ?? "not granted")")
        return .send(.settings(.notificationPermissionChecked(isBlocked: true)))

      case .alert(.dismiss):
        state.alert = nil
        return .none

      case .alert:
        return .none

      case .repositories(.createRandomWorktreeSucceeded(let worktree, _, let pendingID)):
        // Bind this creation's ack (matched by its pending id) to the real
        // worktree id so its first tab resolves it.
        bindWorktreeNewAck(pendingID: pendingID, to: worktree.id, state: &state)
        return .none

      case .repositories(.createRandomWorktreeFailed(_, let message, let pendingID, _, _)):
        return resolveCommandAcks(ok: false, error: message, state: &state) { match in
          if case .worktreeNew(let ackPendingID, _) = match { return ackPendingID == pendingID }
          return false
        }

      case .repositories(.cliWorktreeAckCancelled(let pendingID, let message)):
        // The creation prompt was cancelled before it produced a worktree, or never opened.
        return resolveCommandAcks(
          ok: false, error: message, state: &state
        ) { match in
          if case .worktreeNew(let ackPendingID, _) = match { return ackPendingID == pendingID }
          return false
        }

      case .repositories(.worktreeDeleted(let worktreeID, let repositoryID, _, _)):
        // Deleting a worktree deletes its layout, sessions, and persisted
        // record, host or no host; roster prune cannot reach a hostless
        // layout without risking a merely-unloaded repository's records.
        let remoteHost = state.repositories.repositories[id: repositoryID]?.host
        return .merge(
          resolveCommandAcks(ok: true, state: &state) { match in
            if case .worktreeRemoved(let ackWorktree) = match { return ackWorktree == worktreeID }
            return false
          },
          .run { _ in
            await terminalClient.send(
              .removeWorktreeLayout(worktreeID: worktreeID, remoteHost: remoteHost))
          }
        )

      case .repositories(.delegate(.remoteRepositoryForgotten(let repositoryID, let worktreeIDs))):
        return .run { _ in
          await terminalClient.send(.forgetRemoteRepository(repositoryID, worktreeIDs: worktreeIDs))
        }

      case .repositories(.delegate(.remoteRepositoryRemoved(let host, let worktreeIDs))):
        return .run { _ in
          for worktreeID in worktreeIDs {
            await terminalClient.send(.removeWorktreeLayout(worktreeID: worktreeID, remoteHost: host))
          }
        }

      case .repositories(.archiveWorktreeApplied(let worktreeID)):
        let ackEffect = resolveCommandAcks(ok: true, state: &state) { match in
          if case .worktreeArchived(let ackWorktree) = match { return ackWorktree == worktreeID }
          return false
        }
        // One archived before may be running its delete script in a tab.
        guard state.repositories.sidebarItems[id: worktreeID]?.lifecycle != .deletingScript else { return ackEffect }
        // Roster prune only reaches opened layouts, as for a deleted one above.
        let remoteHost = state.repositories.worktree(for: worktreeID)?.host
        let removal = TerminalClient.Command.removeWorktreeLayout(worktreeID: worktreeID, remoteHost: remoteHost)
        return .merge(ackEffect, .run { _ in await terminalClient.send(removal) })

      case .repositories(.archiveWorktreeApplyFailed(let worktreeID)):
        return resolveCommandAcks(
          ok: false, error: "The worktree could not be found. It may have already been removed.",
          state: &state
        ) { match in
          if case .worktreeArchived(let ackWorktree) = match { return ackWorktree == worktreeID }
          return false
        }

      case .repositories(.archiveScriptCompleted(let worktreeID, let exitCode, _)):
        // Exit 0 proceeds to archive (resolved by `.archiveWorktreeApplied`); a failed or
        // cancelled archive script has no apply to follow, so resolve the ack now.
        guard exitCode != 0 else { return .none }
        // Only resolve for the active archive (row `.archiving`) or a torn-down row
        // (`nil`); a present non-archiving row is a stale/duplicate completion whose
        // ack belongs to a newer operation (the terminating guard kept that newer
        // ack from parking while this row was archiving).
        let lifecycle = state.repositories.sidebarItems[id: worktreeID]?.lifecycle
        guard lifecycle == .archiving || lifecycle == nil else { return .none }
        let message =
          exitCode.map { "Archive script failed (exit code \($0))." } ?? "Archive cancelled."
        return resolveCommandAcks(ok: false, error: message, state: &state) { match in
          if case .worktreeArchived(let ackWorktree) = match { return ackWorktree == worktreeID }
          return false
        }

      case .repositories(.repositoriesRemoved(let repositoryIDs, _)):
        // Removing a repo tears its worktrees' rows down (the row resets to `.idle`
        // this tick, reconcile drops it next), after which an archive-script
        // completion is ignored and would strand a parked ack. Resolve those acks
        // as failure now, while the worktrees are still resolvable, so the later
        // ignored completion is a harmless no-op.
        let removed = Set(repositoryIDs)
        let removedWorktreeIDs = Set(
          state.repositories.repositories
            .filter { removed.contains($0.id) }
            .flatMap(\.worktrees.ids)
        )
        guard !removedWorktreeIDs.isEmpty else { return .none }
        return resolveCommandAcks(
          ok: false, error: "The worktree could not be found. It may have already been removed.",
          state: &state
        ) { match in
          if case .worktreeArchived(let worktreeID) = match { return removedWorktreeIDs.contains(worktreeID) }
          return false
        }

      case .repositories(.repositoryRemovalCompleted(let repoID, let outcome, _)):
        // Resolve a folder-delete ack once removal concludes (the single action
        // that fires for both success and every failure mode).
        let succeeded: Bool
        let error: String?
        switch outcome {
        case .success:
          succeeded = true
          error = nil
        case .failureSilent:
          succeeded = false
          error = "Delete did not complete."
        case .failureWithMessage(let message):
          succeeded = false
          error = message
        }
        return resolveCommandAcks(ok: succeeded, error: error, state: &state) { match in
          if case .folderRemoved(let ackRepoID) = match { return ackRepoID == repoID }
          return false
        }

      case .repositories(.removalQuestion(.dismiss)):
        // A pre-confirmation cancel drains the folder ack; one already past
        // confirmation (its repo is removing) resolves on repositoryRemovalCompleted,
        // so an unrelated dismissal must not drain it.
        let removingRepoIDs = Set(state.repositories.removingRepositoryIDs.keys)
        return resolveCommandAcks(ok: false, error: "Cancelled by user.", state: &state) { match in
          if case .folderRemoved(let ackRepoID) = match { return !removingRepoIDs.contains(ackRepoID) }
          return false
        }

      case .repositories(.deletionQuestion(.dismiss)),
        .repositories(.deletionQuestion(.presented(.delegate(.archive)))):
        // This runs before the question is gone.
        let origin = state.repositories.deletionQuestion?.origin
        return resolveDeletionAck(origin, error: "Cancelled by user.", state: &state)

      case .repositories(.deletionRefused(let origin)):
        return resolveDeletionAck(
          origin, error: "The worktree can't be deleted right now: it is gone or busy, or another dialog is open.",
          state: &state)

      case .repositories(.deleteWorktreeFailed(let message, let worktreeID)):
        return resolveCommandAcks(ok: false, error: message, state: &state) { match in
          if case .worktreeRemoved(let ackWorktree) = match { return ackWorktree == worktreeID }
          return false
        }

      case .repositories(.deleteScriptCompleted(let worktreeID, let exitCode, _)):
        // Exit 0 proceeds to removal (resolved by `.worktreeDeleted`); a failed or
        // cancelled delete has no removal to follow, so resolve the ack now.
        guard exitCode != 0 else { return .none }
        let message =
          exitCode.map { "Delete script failed (exit code \($0))." } ?? "Delete cancelled."
        return resolveCommandAcks(ok: false, error: message, state: &state) { match in
          if case .worktreeRemoved(let ackWorktree) = match { return ackWorktree == worktreeID }
          return false
        }

      case .repositories(.repositoriesLoaded), .repositories(.openRepositoriesFinished):
        // Flush pending deeplinks after initial load completes, even when repositoriesChanged
        // delegate does not fire (e.g., zero repos loaded with no state change).
        guard !state.pendingDeeplinks.isEmpty else { return .none }
        let pending = state.pendingDeeplinks
        state.pendingDeeplinks.removeAll()
        return .merge(pending.map { .send(.deeplink($0)) })

      case .repositories:
        return .none

      case .settings:
        return .none

      case .requestQuit, .requestTerminateAllTerminalSessions, .quitQuestion, .quitAlertAnswered, .quitNow,
        .quitDidNotHappen, .jumpToLatestUnread,
        .menuBarWorktreeSelected, .markAllNotificationsRead, .agentAlertDue, .agentMessageDue, .deeplinkReceived,
        .deeplink, .commandAckTimedOut, .deeplinkConfirmationTimedOut, .deeplinkReferenceOpened,
        .deeplinkInputConfirmation:
        // Handled by `quitReducer`, `notificationsReducer` and `deeplinkReducer` (combined below).
        return .none

      case .commandPalette:
        return .none

      case .terminalEvent(.terminalHasAnySurfaceChanged(let hasAny)):
        state.hasAnyTerminalSurface = hasAny
        return .none

      case .terminalEvent(.commandPaletteToggleRequested(let worktreeID)):
        // Ghostty's toggle action targets the command palette specifically, so force
        // `.commands`; otherwise it would inherit the last-used mode. Selecting the
        // originating worktree only makes sense when the palette is opening.
        guard !state.commandPalette.isPresented else {
          return .send(.commandPalette(.togglePresentInMode(.commands)))
        }
        return .merge(
          .send(.repositories(.selectWorktree(worktreeID))),
          .send(.commandPalette(.togglePresentInMode(.commands)))
        )
      case .terminalEvent(.remoteImagePasteStatusChanged(let status)):
        let id = SidebarMessage.imageUploadID
        switch status {
        case .uploading:
          return .send(.repositories(.showMessage(.progress("Uploading image…", id: id))))
        case .finished:
          return .send(.repositories(.dismissMessage(id)))
        case .failed(let message):
          return .send(.repositories(.showMessage(.failure(message, id: id))))
        }

      case .terminalEvent(.setupScriptConsumed(let worktreeID)):
        return .send(.repositories(.worktreeCreationSettled(worktreeID)))

      case .terminalEvent(.blockingScriptCompleted(let worktreeID, let kind, let exitCode, let tabId)):
        switch kind {
        case .script:
          return .send(
            .repositories(
              .scriptCompleted(
                worktreeID: worktreeID,
                kind: kind,
                exitCode: exitCode,
                tabId: tabId
              )
            )
          )
        case .archive:
          return .send(.repositories(.archiveScriptCompleted(worktreeID: worktreeID, exitCode: exitCode, tabId: tabId)))
        case .delete:
          return .send(.repositories(.deleteScriptCompleted(worktreeID: worktreeID, exitCode: exitCode, tabId: tabId)))
        }

      case .terminalEvent(.worktreeProjectionChanged(let worktreeID, var projection)):
        guard let row = state.repositories.sidebarItems[id: worktreeID] else { return .none }
        // Archived rows render no running-state dots, so terminal truth must
        // not re-inject them (see `stripsArchivedRunningScripts`).
        if !projection.runningScripts.isEmpty,
          state.repositories.stripsArchivedRunningScripts(for: worktreeID, lifecycle: row.lifecycle)
        {
          projection.runningScripts = []
        }
        let projectedSurfaces = Set(projection.surfaceIDs)
        // Re-fan-out only for surfaces this projection ADDS to the row;
        // steady-state churn (notification arrival, focus changes) keeps the
        // surfaceIDs set stable and skips this entirely.
        let addedSurfaces = projectedSurfaces.subtracting(row.surfaceIDs)
        let pendingProjectedSurfaces = projectedSurfaces.intersection(state.repositories.pendingAgentRehydrateSurfaces)
        state.repositories.pendingAgentRehydrateSurfaces.subtract(pendingProjectedSurfaces)
        let restoredAddedSurfaces: Set<UUID> =
          addedSurfaces.isEmpty && pendingProjectedSurfaces.isEmpty || state.agentPresence.bySurface.isEmpty
          ? []
          : addedSurfaces.union(pendingProjectedSurfaces).filter { state.agentPresence.bySurface[$0] != nil }
        let projectionEffect: Effect<Action> = .send(
          .repositories(
            .sidebarItems(
              .element(id: worktreeID, action: .terminalProjectionChanged(projection))
            )
          )
        )
        // Backstop the `.tabCreated` one-shot: a surface-bearing projection
        // re-resolves the worktree-new ack and settles progress if that event
        // was shed, so the CLI never rides its watchdog.
        var readyEffect: Effect<Action> = .none
        if !projection.surfaceIDs.isEmpty {
          let ackBackstop = resolveCommandAcks(
            ok: true, resourceID: Self.percentEncodedID(worktreeID.rawValue), state: &state
          ) { match in
            if case .worktreeNew(_, let boundID?) = match { return boundID == worktreeID }
            return false
          }
          let settle: Effect<Action> =
            row.lifecycle == .pending
            ? .send(.repositories(.worktreeCreationSettled(worktreeID)))
            : .none
          readyEffect = .merge(ackBackstop, settle)
        }
        guard !restoredAddedSurfaces.isEmpty else { return .merge(projectionEffect, readyEffect) }
        // Keep the delegate hop here: `projectionEffect` must apply
        // `terminalProjectionChanged` first so the fan-out reads the updated
        // `surfaceIDs`. A direct `agentPresenceFanOutEffect(...)` would
        // capture pre-projection state and miss the new surface.
        return .merge(
          .concatenate(
            projectionEffect,
            .send(.agentPresence(.delegate(.surfacesChanged(restoredAddedSurfaces))))
          ),
          readyEffect
        )

      case .terminalEvent(.surfaceCreated(let worktreeID, let id)):
        // Resolve tab-new / surface-split acks once the supplied id lands.
        return resolveCommandAcks(ok: true, state: &state) { match in
          switch match {
          case .tabInWorktree(let ackWorktree, let tabID):
            return ackWorktree == worktreeID && tabID == id
          case .surfaceSplit(let ackWorktree, let surfaceID):
            return ackWorktree == worktreeID && surfaceID == id
          default:
            return false
          }
        }

      case .terminalEvent(.tabCreated(let worktreeID)):
        // Resolve worktree-new acks once the new worktree's first tab exists,
        // returning the created worktree id to the CLI.
        let ackEffect = resolveCommandAcks(
          ok: true, resourceID: Self.percentEncodedID(worktreeID.rawValue), state: &state
        ) { match in
          if case .worktreeNew(_, let boundID?) = match { return boundID == worktreeID }
          return false
        }
        // A hosted tab is the worktree's readiness condition, so clear the
        // creation-progress state here regardless of the setup-script path
        // (empty script, skip, or hydrated layout never emit `.setupScriptConsumed`).
        return .merge(ackEffect, .send(.repositories(.worktreeCreationSettled(worktreeID))))

      case .terminalEvent(.surfaceCreationFailed(let worktreeID, let attemptedID, let message)):
        // An ordinary tab / split failure: resolve only its own ack. It never
        // touches `.pending` or the worktree-new ack, which belong to the
        // initial-tab bootstrap (`.initialTabCreationFailed`).
        return resolveCommandAcks(ok: false, error: message, state: &state) { match in
          switch match {
          case .tabInWorktree(let ackWorktree, let tabID):
            return ackWorktree == worktreeID && tabID == attemptedID
          case .surfaceSplit(let ackWorktree, let surfaceID):
            return ackWorktree == worktreeID && surfaceID == attemptedID
          default:
            return false
          }
        }

      case .terminalEvent(.initialTabCreationFailed(let worktreeID, let message)):
        // The first tab could not be hosted: fail the worktree-new ack and
        // settle the creation-progress state so the worktree shows with no tabs
        // (a valid empty state to retry from).
        let ackEffect = resolveCommandAcks(ok: false, error: message, state: &state) { match in
          if case .worktreeNew(_, let boundID?) = match { return boundID == worktreeID }
          return false
        }
        return .merge(ackEffect, .send(.repositories(.worktreeCreationSettled(worktreeID))))

      case .terminalEvent(.tabRemoved(let worktreeID, let tabID)):
        let ackEffect = resolveCommandAcks(ok: true, state: &state) { match in
          if case .tabRemoved(let ackWorktree, let removed) = match {
            return ackWorktree == worktreeID && removed == tabID
          }
          return false
        }
        return ackEffect

      case .terminalEvent(.tabRenamed(let worktreeID, let tabID, let applied)):
        return resolveCommandAcks(
          ok: applied,
          error: applied ? nil : "The tab could not be renamed. It may have been closed.",
          state: &state
        ) { match in
          guard case .tabRenamed(let ackWorktree, let renamed) = match else { return false }
          return ackWorktree == worktreeID && renamed == tabID
        }

      case .terminalEvent(.tabInputSent(let requestID, let delivery)):
        return resolveCommandAcks(
          ok: delivery == .delivered, error: delivery.failureMessage, state: &state
        ) { $0 == .tabInputSent(requestID: requestID) }

      case .terminalEvent(.worktreeStateTornDown):
        // The manager already detached the layout; nothing app-level remains.
        return .none

      case .terminals(.layouts(.element(let worktreeID, .runtime(.wakeCompleted(let tabID))))):
        // A woken content is a fresh instance whose chrome missed any presence
        // fan-out that ran while the tab was unprovisioned (restored layouts);
        // replay the current snapshot.
        guard
          let contentID = state.terminals.layouts[id: worktreeID]?.layout
            .pane(containingTab: tabID)?.tabs[id: tabID]?.content.id
        else { return .none }
        let presence = state.agentPresence
        return .run { @MainActor _ in
          writeAgentChrome(for: [contentID.rawValue], presence: presence)
        }

      case .terminals:
        return .none

      case .terminalEvent(.surfacesClosed(let worktreeID, let ids)):
        guard !ids.isEmpty else { return .none }
        let ackEffect = resolveCommandAcks(ok: true, state: &state) { match in
          if case .surfaceClosed(let ackWorktree, let surfaceID) = match {
            return ackWorktree == worktreeID && ids.contains(surfaceID)
          }
          return false
        }
        let presenceEffect: Effect<Action> =
          ids.count == 1
          ? .send(.agentPresence(.surfaceClosed(ids.first!)))
          : .send(.agentPresence(.surfacesClosed(ids)))
        return .merge(presenceEffect, ackEffect)

      case .terminalEvent(.agentHookEventReceived(let event)):
        return .send(
          .agentPresence(
            .hookEventReceived(
              event,
              isViewed: event.eventName == .idle && terminalClient.isSurfaceViewed(event.surfaceID)
            )
          )
        )

      case .terminalEvent(.programStatusReceived(let surfaceID, let report)):
        return .send(
          .agentPresence(
            .programStatusReceived(
              surfaceID: surfaceID,
              report: report,
              isViewed: report.state == .done && terminalClient.isSurfaceViewed(surfaceID)
            )
          )
        )

      case .terminalEvent(.focusChanged(_, let surfaceID)), .terminalEvent(.surfaceViewed(let surfaceID)):
        return .send(.agentPresence(.viewed(surfaceID: surfaceID)))

      case .terminalEvent(.tabMarkedRead(let surfaceID)):
        return .send(.repositories(.agentStatus(.markTabRead(surfaceID: surfaceID))))

      case .terminalEvent:
        return .none
      }
    }
    core
    quitReducer
      .ifLet(\.$quitQuestion, action: \.quitQuestion) { EmptyReducer<QuitQuestion, QuitQuestion.Answer>() }
    notificationsReducer
    deeplinkReducer
    commandPaletteReducer
    Scope(state: \.terminals, action: \.terminals) {
      TerminalsFeature()
    }
    Scope(state: \.agentPresence, action: \.agentPresence) {
      AgentPresenceFeature()
    }
    Scope(state: \.repositories, action: \.repositories) {
      RepositoriesFeature()
    }
    Scope(state: \.settings, action: \.settings) {
      SettingsFeature()
    }
    Scope(state: \.commandPalette, action: \.commandPalette) {
      CommandPaletteFeature()
    }
    .ifLet(\.$deeplinkInputConfirmation, action: \.deeplinkInputConfirmation) {
      DeeplinkInputConfirmationFeature()
    }
    Reduce { state, action in
      // Cold-path gate. Without this, an agent storm fires
      // `recomputeWorktreeMenuSnapshotIfChanged` hundreds of times per second
      // (URL flatMap + 8-field Equatable diff each) only for the Equatable
      // diff to find a no-op. The gate skips the recompute itself for
      // actions that demonstrably can't change a snapshot input (#289).
      guard action.affectsWorktreeMenuSnapshot else { return .none }
      state.recomputeWorktreeMenuSnapshotIfChanged()
      return .none
    }
    waitingLinksReducer
    dockBadgeReducer
  }

  // MARK: - Agent presence fan-out.

  /// Routes `agentPresence.delegate.surfacesChanged` into per-row deltas. Each
  /// affected row gets `agentSnapshotChanged` with the badge list + activity
  /// flag; the row's `isTaskRunning` derives from `hasAgentActivity` so flipping
  /// the latter shimmers the sidebar without a separate projection dispatch.
  private func agentPresenceFanOutEffect(
    surfaces: Set<UUID>,
    state: State
  ) -> Effect<Action> {
    // Resolved by scanning the rows rather than through `surfaceToItemID`: that
    // computed property materializes a dictionary of every row's surfaces on
    // each access, and an agent storm only ever needs the rows behind `surfaces`.
    var affectedRowIDs: Set<SidebarItemID> = []
    for row in state.repositories.sidebarItems
    where row.surfaceIDs.contains(where: surfaces.contains) {
      affectedRowIDs.insert(row.id)
    }
    return agentSnapshotEffects(
      for: affectedRowIDs,
      tabSurfaceIDs: surfaces,
      state: state
    )
  }

  // Per-surface fan-out, deliberately separate from `agentPresenceFanOutEffect`:
  // it pushes the raw agent set to each `GhosttySurfaceView` for paste routing.
  private func imagePasteAgentFanOutEffect(
    surfaces: Set<UUID>,
    state: State
  ) -> Effect<Action> {
    .merge(
      surfaces.map { surfaceID in
        let agents = state.agentPresence.bySurface[surfaceID] ?? []
        return .run { _ in
          await terminalClient.send(.setImagePasteAgents(surfaceID: surfaceID, agents: agents))
        }
      }
    )
  }

  /// Settings sidebar names resolve like the main sidebar's: a title given
  /// there overrides the repository's directory name, otherwise
  /// identically-named directories are indistinguishable in settings.
  private static func settingsRepositorySummaries(
    repositories: IdentifiedArrayOf<Repository>,
    sidebar: SidebarState,
    overriding savedRepositoryIDs: Set<Repository.ID> = [],
    title: (Repository) -> String? = { _ in nil },
    color: RepositoryColor? = nil
  ) -> [SettingsRepositorySummary] {
    repositories.map { repository in
      let isSaved = savedRepositoryIDs.contains(repository.id)
      let customTitle = isSaved ? title(repository) : sidebar.customTitle(for: repository)
      return SettingsRepositorySummary(
        id: repository.id.rawValue,
        name: Repository.sidebarDisplayName(custom: customTitle, fallback: repository.name),
        isGitRepository: repository.isGitRepository,
        host: repository.host,
        rootURL: repository.rootURL,
        color: isSaved ? color : sidebar.customColor(for: repository)
      )
    }
  }

  /// Re-sweeps LaunchServices off the main thread, debounced so a launch that is
  /// immediately followed by an activation resolves once. Emits nothing when the
  /// installed set is unchanged, which is the common case.
  private func refreshInstalledOpenActionsEffect(current: [OpenWorktreeAction]) -> Effect<Action> {
    .run { [openActionAvailability, clock] send in
      try await clock.sleep(for: .milliseconds(250))
      let installed = openActionAvailability.installedActions()
      guard installed != current else { return }
      await send(.installedOpenActionsResolved(installed))
    }
    .cancellable(id: CancelID.installedOpenActions, cancelInFlight: true)
  }

  /// Loads the selected worktree's repository settings off the main actor: it is a disk
  /// read, and a held arrow key would otherwise read a file per row it crosses.
  /// `.worktreeSettingsLoaded` drops a result whose row is no longer selected, so a
  /// superseded read is harmless as well as cancelled.
  /// Puts the hibernation side of a worktree switch on the click's own turn.
  ///
  /// The terminal client hop is a task away, and by the time it lands the strip
  /// and the pane already render the incoming worktree — so waking through it
  /// spends frames on a pane whose content has no renderer yet. `Effect.send`
  /// reaches the child reducer inside this same `send`, which starts the
  /// surface build first. The equality check mirrors the manager's own dedupe
  /// of a repeat selection.
  private static func terminalSelectionEffect(
    current: Worktree.ID?,
    next: Worktree.ID?
  ) -> Effect<Action> {
    guard current != next else { return .none }
    return .send(.terminals(.selectedWorktreeChanged(next)))
  }

  static func loadWorktreeSettingsEffect(
    key: RepositorySettingsKey,
    worktreeID: Worktree.ID
  ) -> Effect<Action> {
    .run { send in
      await send(
        .worktreeSettingsLoaded(key.currentSettings(), worktreeID: worktreeID, source: key.id)
      )
    }
    .cancellable(id: CancelID.worktreeSettings, cancelInFlight: true)
  }

  private func agentSnapshotEffects(
    for rowIDs: Set<SidebarItemID>,
    tabSurfaceIDs: Set<UUID>,
    state: State
  ) -> Effect<Action> {
    let presence = state.agentPresence
    var effects: [Effect<Action>] = []
    for rowID in rowIDs {
      guard let row = state.repositories.sidebarItems[id: rowID] else { continue }
      let snapshot = presence.rowSnapshot(across: row.surfaceIDs)
      effects.append(
        .send(
          .repositories(
            .sidebarItems(.element(id: rowID, action: .agentSnapshotChanged(snapshot)))
          )
        )
      )
    }
    // Per-tab badge fan-out: write each affected content's chrome directly.
    // Chrome is content-owned and observable, so the strips re-render per tab
    // without routing terminal state through the layout reducer.
    writeAgentChrome(for: tabSurfaceIDs, presence: presence)
    return .merge(effects)
  }

  private func writeAgentChrome(
    for surfaceIDs: some Sequence<UUID>,
    presence: AgentPresenceFeature.State
  ) {
    for surfaceID in surfaceIDs {
      guard
        let chrome = contentRuntime.content(for: ContentID(rawValue: surfaceID))?.chrome
          as? TerminalTabChrome
      else { continue }
      // Sorted, so the first is the most urgent.
      let agent = presence.rowSnapshot(across: [surfaceID]).statuses.first
      if chrome.agent != agent { chrome.agent = agent }
    }
  }

  // MARK: - Open worktree.

  private enum OpenWorktreeSource: String {
    case toolbar
    case contextMenu
    case revealInFinder
  }

  private func openWorktreeEffect(
    worktree: Worktree,
    action: OpenWorktreeAction,
    source: OpenWorktreeSource,
    state: State
  ) -> Effect<Action> {
    // Orphan rows can't be opened anywhere meaningful; bail out
    // before invoking the workspace / terminal client.
    if worktree.isMissing {
      appLogger.info("Ignoring open of missing worktree \(worktree.id) from \(source.rawValue)")
      return .none
    }
    // A remote SSH worktree opens only via an editor whose Remote-SSH CLI can
    // express the host (`remoteOpenInvocation`, shared with the UI gates). The
    // local `$EDITOR` terminal path and Finder don't apply remotely. Gated here
    // too since a hotkey can reach the reducer without the UI.
    if let host = worktree.host {
      let remotePath = worktree.location.workingDirectoryPath
      guard action != .editor,
        action.remoteOpenInvocation(host: host, remotePath: remotePath) != nil
      else {
        appLogger.info(
          "Rejecting open of remote worktree \(worktree.id) in \(action.settingsID) from \(source.rawValue)"
        )
        // A hotkey / deeplink can reach a non-capable action the UI gates out, so
        // surface why nothing opened instead of failing silently.
        return .send(.openWorktreeFailed(.remoteOpenUnsupported(action, host: host, remotePath: remotePath)))
      }
      return .run { send in
        await workspaceClient.open(action, worktree) { error in
          send(.openWorktreeFailed(error))
        }
      }
    }
    guard action == .editor else {
      return .run { send in
        await workspaceClient.open(action, worktree) { error in
          send(.openWorktreeFailed(error))
        }
      }
    }
    let shouldRunSetupScript =
      state.repositories.sidebarItems[id: worktree.id]?.lifecycle == .pending
    return .run { _ in
      await terminalClient.send(
        .createTabWithInput(
          worktree,
          input: "$EDITOR",
          runSetupScriptIfNew: shouldRunSetupScript
        )
      )
    }
  }
}
