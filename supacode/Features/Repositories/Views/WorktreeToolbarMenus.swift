import AppKit
import ComposableArchitecture
import OrderedCollections
import Sharing
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

extension WorktreeDetailView {
  struct ScriptMenuIdentity: Hashable {
    let rootURL: URL
    let repoFingerprints: [ScriptFingerprint]
    let globalFingerprints: [ScriptFingerprint]
    // The label and per-item run/stop entries render running state, so the
    // cached NSMenu must rebuild when it changes (#573).
    let runningScriptIDs: Set<UUID>
  }

  // NSMenu cache key for the Open menu, mirroring `ScriptMenuIdentity`. AppKit
  // caches a toolbar Menu's item state, so without a fresh identity the per-item
  // `.disabled` gates go stale on a worktree switch. Keyed on `host` (drives
  // `canOpen` + the Finder gate) and `selection` (the primary item's state).
  // `remoteOpenPath` is intentionally excluded: capability is path-independent,
  // so keying on it would only force needless rebuilds.
  fileprivate struct OpenMenuIdentity: Hashable {
    let host: RemoteHost?
    let selection: OpenWorktreeAction
    /// The menu's item list, so installing an editor rebuilds the cached NSMenu.
    let installed: [OpenWorktreeAction]
  }

  struct ScriptFingerprint: Hashable {
    let id: UUID
    let displayName: String
    let resolvedSystemImage: String
    let resolvedTintColor: RepositoryColor
    let isCommandBlank: Bool

    init(_ script: ScriptDefinition) {
      id = script.id
      displayName = script.displayName
      resolvedSystemImage = script.resolvedSystemImage
      resolvedTintColor = script.resolvedTintColor
      isCommandBlank = script.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
  }

  /// The Open menu's own inputs. Split off `WorktreeToolbarState` because the
  /// editor list and the selection live on the app store, which `OpenMenuHost`
  /// reads in a View body of its own.
  fileprivate struct OpenMenuState {
    let remoteOpenHost: RemoteHost?
    let remoteOpenPath: String
    let selection: OpenWorktreeAction
    let installed: [OpenWorktreeAction]

    /// Whether `action` can open this worktree: local everywhere, remote only
    /// via an editor whose Remote-SSH CLI can express the host.
    func canOpen(_ action: OpenWorktreeAction) -> Bool {
      guard let remoteOpenHost else { return true }
      return action.remoteOpenInvocation(host: remoteOpenHost, remotePath: remoteOpenPath) != nil
    }

    /// A dedicated "Open With" tooltip reason `action` is disabled for this
    /// host, or `nil` if none applies. Delegates to the shared capability model.
    func remoteOpenDisabledReason(_ action: OpenWorktreeAction) -> String? {
      guard let remoteOpenHost else { return nil }
      return action.remoteOpenDisabledReason(host: remoteOpenHost, remotePath: remoteOpenPath)
    }

    // NSMenu cache key for the Open menu. See `OpenMenuIdentity`.
    var menuIdentity: OpenMenuIdentity {
      OpenMenuIdentity(host: remoteOpenHost, selection: selection, installed: installed)
    }
  }

  /// The script menu's own inputs. Split off `WorktreeToolbarState` because the
  /// script lists live on the app store, which `ScriptMenuHost` reads in a View
  /// body of its own.
  fileprivate struct ScriptMenuState {
    let rootURL: URL
    let repoScripts: [ScriptDefinition]
    /// False while the selected repository's settings are still being read, when
    /// `repoScripts` is empty for want of an answer rather than for want of scripts.
    let hasLoadedRepoScripts: Bool
    let globalScripts: [ScriptDefinition]
    let runningScriptIDs: Set<UUID>

    var allScripts: [ScriptDefinition] {
      .merged(repo: repoScripts, global: globalScripts)
    }

    // Drop globals shadowed by repo IDs (handled by `merged`) and globals with
    // empty commands so half-configured entries don't surface in N repo toolbars.
    var visibleGlobalScripts: [ScriptDefinition] {
      Array(allScripts.dropFirst(repoScripts.count))
        .filter { !$0.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    // NSMenu cache key — fingerprint covers only what the toolbar Menu actually renders
    // (display name, icon, tint, has-command). Editing a command body is a no-op for the
    // identity, which avoids per-keystroke menu rebuilds while still catching renames.
    var menuIdentity: ScriptMenuIdentity {
      ScriptMenuIdentity(
        rootURL: rootURL,
        repoFingerprints: repoScripts.map(ScriptFingerprint.init),
        globalFingerprints: globalScripts.map(ScriptFingerprint.init),
        runningScriptIDs: runningScriptIDs,
      )
    }

    /// The first `.run`-kind script, if any. Nothing is primary until the repository's
    /// scripts land: the globals alone would name a script the repository overrides.
    var primaryScript: ScriptDefinition? {
      hasLoadedRepoScripts ? allScripts.primaryScript : nil
    }

    /// Whether any `.run`-kind script is currently running.
    var hasRunningRunScript: Bool {
      allScripts.hasRunningRunScript(in: runningScriptIDs)
    }
  }

  /// Toolbar Open menu host. The toolbar closure is deferred past the detail
  /// body's observation scope, so the editor list and the selection have to be
  /// read here for the menu to invalidate — and only the menu — when they move.
  fileprivate struct OpenMenuHost: View {
    let store: StoreOf<AppFeature>
    let remoteOpenHost: RemoteHost?
    let remoteOpenPath: String
    let onOpenWorktree: (OpenWorktreeAction) -> Void
    let onOpenActionSelectionChanged: (OpenWorktreeAction) -> Void
    let onRevealInFinder: () -> Void

    var body: some View {
      let state = OpenMenuState(
        remoteOpenHost: remoteOpenHost,
        remoteOpenPath: remoteOpenPath,
        selection: store.openActionSelection,
        installed: store.installedOpenActions
      )
      OpenMenuView(
        state: state,
        onOpenWorktree: onOpenWorktree,
        onOpenActionSelectionChanged: onOpenActionSelectionChanged,
        onRevealInFinder: onRevealInFinder
      )
      // Rebuild the NSMenu when the host/selection changes so per-item
      // `.disabled` gates don't go stale across a worktree switch.
      .id(state.menuIdentity)
      .transaction { $0.animation = nil }
    }
  }

  /// Toolbar script menu host. Same reason as `OpenMenuHost`: the script lists
  /// are read here so a script edit invalidates this leaf and nothing else.
  fileprivate struct ScriptMenuHost: View {
    let store: StoreOf<AppFeature>
    let rootURL: URL
    let runningScriptIDs: Set<UUID>
    let onRunScript: () -> Void
    let onRunNamedScript: (ScriptDefinition) -> Void
    let onStopScript: (ScriptDefinition) -> Void
    let onStopRunScripts: () -> Void
    let onManageRepoScripts: () -> Void
    let onManageGlobalScripts: () -> Void

    var body: some View {
      let state = ScriptMenuState(
        rootURL: rootURL,
        repoScripts: store.repoScripts,
        hasLoadedRepoScripts: store.hasLoadedRepoScripts,
        globalScripts: store.globalScripts,
        runningScriptIDs: runningScriptIDs
      )
      ScriptMenu(
        state: state,
        onRunScript: onRunScript,
        onRunNamedScript: onRunNamedScript,
        onStopScript: onStopScript,
        onStopRunScripts: onStopRunScripts,
        onManageRepoScripts: onManageRepoScripts,
        onManageGlobalScripts: onManageGlobalScripts
      )
      // Rebuild the NSMenu when any field changes (#280) so renames propagate without a worktree switch.
      .id(state.menuIdentity)
      .transaction { $0.animation = nil }
    }
  }

  /// `overrides` is passed in (never read from a local `@Shared` here): the
  /// shared reference is cached weakly, so constructing one per call would
  /// re-read the settings file on every render.
  static func resolveShortcutDisplay(
    for shortcut: AppShortcut,
    overrides: [AppShortcutID: AppShortcutOverride],
    fallback: String = "none"
  ) -> String {
    let display = shortcut.effective(from: overrides)?.display ?? fallback
    return display.isEmpty ? fallback : display
  }
}

/// Menu with primary action for opening the worktree in the toolbar.
/// Click opens the resolved editor; the submenu picks another, or Finder.
private struct OpenMenuView: View {
  let state: WorktreeDetailView.OpenMenuState
  let onOpenWorktree: (OpenWorktreeAction) -> Void
  let onOpenActionSelectionChanged: (OpenWorktreeAction) -> Void
  let onRevealInFinder: () -> Void
  @Shared(.settingsFile) private var settingsFile

  var body: some View {
    let installed = state.installed
    let availableActions = installed.filter { $0 != .finder }
    let resolved = OpenWorktreeAction.availableSelection(state.selection, installed: installed)
    // The primary (single-click) action is the resolved selected editor
    // (Finder falls back to the first available editor). It is NOT substituted
    // when it can't open the worktree, which would diverge from ⌘O / the menu
    // bar; instead it's disabled and the user picks a capable editor from the
    // submenu.
    let primarySelection: OpenWorktreeAction? = resolved == .finder ? availableActions.first : resolved
    if let primarySelection {
      let canOpenPrimary = state.canOpen(primarySelection)
      Menu {
        Group {
          ForEach(availableActions) { action in
            let isDefault = action == primarySelection
            Button {
              onOpenActionSelectionChanged(action)
              onOpenWorktree(action)
            } label: {
              OpenWorktreeActionMenuLabelView(action: action)
            }
            .buttonStyle(.plain)
            .help(openActionHelpText(for: action, isDefault: isDefault))
            .disabled(!state.canOpen(action))
          }
          Divider()
          Button {
            onRevealInFinder()
          } label: {
            OpenWorktreeActionMenuLabelView(action: .finder)
          }
          .help("Reveal in Finder (\(revealInFinderShortcut))")
          .disabled(state.remoteOpenHost != nil)
        }
      } label: {
        // Icon-only toolbar label (icon + system chevron). Plain `Label`
        // with no `.labelStyle` so the toolbar collapses the title yet
        // leaves customization intact.
        Label {
          Text(primarySelection.labelTitle)
        } icon: {
          OpenWorktreeActionIcon(action: primarySelection)
        }
      } primaryAction: {
        // Single-click never opens an editor that can't reach the worktree;
        // the submenu stays available for picking a capable one.
        guard canOpenPrimary else { return }
        onOpenWorktree(primarySelection)
      }
      .help(openActionHelpText(for: primarySelection, isDefault: true))
    }
  }

  private var revealInFinderShortcut: String {
    WorktreeDetailView.resolveShortcutDisplay(
      for: AppShortcuts.revealInFinder,
      overrides: settingsFile.global.shortcutOverrides
    )
  }

  private func openActionHelpText(for action: OpenWorktreeAction, isDefault: Bool) -> String {
    if let reason = state.remoteOpenDisabledReason(action) { return reason }
    guard isDefault else { return action.title }
    let display = WorktreeDetailView.resolveShortcutDisplay(
      for: AppShortcuts.openWorktree,
      overrides: settingsFile.global.shortcutOverrides
    )
    return "\(action.title) (\(display))"
  }
}

/// Menu with primary action for running scripts in the toolbar.
/// Click runs the default script, stops running scripts, or opens settings;
/// long-press/arrow opens the full script list.
private struct ScriptMenu: View {
  let state: WorktreeDetailView.ScriptMenuState
  let onRunScript: () -> Void
  let onRunNamedScript: (ScriptDefinition) -> Void
  let onStopScript: (ScriptDefinition) -> Void
  let onStopRunScripts: () -> Void
  let onManageRepoScripts: () -> Void
  let onManageGlobalScripts: () -> Void
  @Shared(.settingsFile) private var settingsFile

  private var primaryScript: ScriptDefinition? {
    state.primaryScript
  }

  var body: some View {
    let hasRunning = state.hasRunningRunScript
    Menu {
      scriptButtons(for: state.repoScripts)
      let visibleGlobals = state.visibleGlobalScripts
      if !visibleGlobals.isEmpty {
        if !state.repoScripts.isEmpty {
          Divider()
        }
        Section("Global") {
          scriptButtons(for: visibleGlobals)
        }
      }
      if !state.allScripts.isEmpty {
        Divider()
      }
      Button("Manage Repo Scripts…") {
        onManageRepoScripts()
      }
      .help("Open repository settings to manage repo scripts.")
      Button("Manage Global Scripts…") {
        onManageGlobalScripts()
      }
      .help("Open settings to manage global scripts.")
    } label: {
      scriptLabel(hasRunning: hasRunning)
    } primaryAction: {
      if hasRunning {
        onStopRunScripts()
      } else {
        // The reducer decides: run the primary script, or open whichever settings pane
        // the user has to visit to configure one. Branching here too would answer from
        // an empty `repoScripts` while the repository's are still being read, and send
        // a repository that defines its own scripts to the global pane.
        onRunScript()
      }
    }
    .help(primaryHelpText(hasRunning: hasRunning))
  }

  @ViewBuilder
  private func scriptButtons(for scripts: [ScriptDefinition]) -> some View {
    ForEach(scripts) { script in
      let isRunning = state.runningScriptIDs.contains(script.id)
      let hasCommand = !script.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      Button {
        if isRunning {
          onStopScript(script)
        } else {
          onRunNamedScript(script)
        }
      } label: {
        Label {
          Text(isRunning ? "Stop \(script.displayName)" : script.displayName)
        } icon: {
          Image.tintedSymbol(
            isRunning ? "stop" : script.resolvedSystemImage,
            color: script.resolvedTintColor.nsColor,
          )
        }
      }
      .disabled(!isRunning && !hasCommand)
      .help(scriptButtonHelp(script: script, isRunning: isRunning, hasCommand: hasCommand))
    }
  }

  private func scriptButtonHelp(script: ScriptDefinition, isRunning: Bool, hasCommand: Bool) -> String {
    if isRunning { return "Stop \(script.displayName)." }
    if !hasCommand { return "\"\(script.displayName)\" has no command. Configure it in Settings." }
    return "Run \(script.displayName)."
  }

  @ViewBuilder
  private func scriptLabel(hasRunning: Bool) -> some View {
    let icon = hasRunning ? "stop" : (primaryScript?.resolvedSystemImage ?? "play")
    let label = hasRunning ? "Stop" : (primaryScript?.displayName ?? "Run")
    // Icon-only toolbar label (icon + system chevron). No `.labelStyle` so the
    // toolbar collapses the title while keeping customization intact.
    Label {
      Text(label)
    } icon: {
      Image(systemName: icon)
        .accessibilityHidden(true)
    }
  }

  private func primaryHelpText(hasRunning: Bool) -> String {
    let overrides = settingsFile.global.shortcutOverrides
    if hasRunning {
      let display = AppShortcuts.stopRunScript.effective(from: overrides)?.display ?? "none"
      return "Stop Script (\(display))"
    }
    guard primaryScript != nil else {
      return "Configure scripts in Settings."
    }
    let display = AppShortcuts.runScript.effective(from: overrides)?.display ?? "none"
    return "Run Script (\(display))"
  }
}

/// Composes the toolbar's own pieces rather than `WorktreeToolbarContent`,
/// whose menus now read the app store that a preview has no way to boot.
@MainActor
private struct WorktreeToolbarPreview: View {
  private let titleContent: WorktreeToolbarTitleContent
  private let openMenuState: WorktreeDetailView.OpenMenuState
  private let scriptMenuState: WorktreeDetailView.ScriptMenuState

  init() {
    titleContent = .git(
      .init(
        displayTitle: "feature/toolbar-preview",
        branchName: "feature/toolbar-preview",
        repositoryName: "supacode",
        repositoryColor: .blue,
        worktreeSubtitle: "toolbar-preview",
        worktreeTint: nil,
        accent: .pinned,
        rootURL: URL(fileURLWithPath: "/tmp/preview"),
        hostInfo: nil
      )
    )
    openMenuState = WorktreeDetailView.OpenMenuState(
      remoteOpenHost: nil,
      remoteOpenPath: "/tmp/preview",
      selection: .finder,
      installed: OpenWorktreeAction.menuOrder
    )
    scriptMenuState = WorktreeDetailView.ScriptMenuState(
      rootURL: URL(fileURLWithPath: "/tmp/preview"),
      repoScripts: [ScriptDefinition(kind: .run, command: "npm run dev")],
      hasLoadedRepoScripts: true,
      globalScripts: [],
      runningScriptIDs: []
    )
  }

  var body: some View {
    NavigationStack {
      Text("Worktree Toolbar")
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .toolbar {
      ToolbarItem(placement: .navigation) {
        WorktreeToolbarTitleView(content: titleContent)
      }
      ToolbarSpacer(.flexible)
      ToolbarItem {
        OpenMenuView(
          state: openMenuState,
          onOpenWorktree: { _ in },
          onOpenActionSelectionChanged: { _ in },
          onRevealInFinder: {}
        )
      }
      ToolbarSpacer(.fixed)
      ToolbarItem {
        ScriptMenu(
          state: scriptMenuState,
          onRunScript: {},
          onRunNamedScript: { _ in },
          onStopScript: { _ in },
          onStopRunScripts: {},
          onManageRepoScripts: {},
          onManageGlobalScripts: {}
        )
      }
    }
    .frame(width: 900, height: 160)
  }
}

#Preview("Worktree Toolbar") {
  WorktreeToolbarPreview()
}
