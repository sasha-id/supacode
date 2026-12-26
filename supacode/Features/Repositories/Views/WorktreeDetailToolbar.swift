import AppKit
import ComposableArchitecture
import OrderedCollections
import Sharing
import SupacodeSettingsFeature
import SupacodeSettingsShared
import SwiftUI

extension WorktreeDetailView {
  fileprivate struct WorktreeToolbarState {
    // Folders have no git remote, so the PR payload is scoped to
    // `.git` — this makes "folder with a pull request" unrepresentable.
    enum Kind {
      case git(pullRequest: ForgePullRequest?)
      case folder
    }

    let titleContent: WorktreeToolbarTitleContent
    let rootURL: URL
    let kind: Kind
    // The remote open host + path; `nil` host means local. Each toolbar Open
    // menu editor is enabled only when it can express the host (`canOpen`).
    let remoteOpenHost: RemoteHost?
    let remoteOpenPath: String
    let runningScriptIDs: Set<UUID>

    var isFolder: Bool {
      if case .folder = kind { true } else { false }
    }

    var pullRequest: ForgePullRequest? {
      if case .git(let pullRequest) = kind { pullRequest } else { nil }
    }
  }

  fileprivate struct WorktreeDetailToolbar: ToolbarContent {
    let store: StoreOf<AppFeature>
    let terminalManager: WorktreeTerminalManager
    let repositoriesStore: StoreOf<RepositoriesFeature>
    /// Terminal-derived scheme for the `.navigation` item, whose detached host
    /// (`.sharedBackgroundVisibility(.hidden)`) ignores `window.appearance`.
    let scheme: ColorScheme
    let showsToolbarPlaceholder: Bool
    // Worktree present but content still loading; the git + bell toggles are valid,
    // so render them for real instead of skeletons (cold boot keeps the skeletons).
    let showsLoadingWorktree: Bool
    let hasActiveWorktree: Bool
    let selectedWorktree: Worktree?
    let selectedRow: SelectedWorktreeSlice?
    let repositories: RepositoriesFeature.State
    let inspectorPane: WorktreeInspectorPane
    let inspectorPresented: Bool
    let onSelectNotification: (Worktree.ID, WorktreeTerminalNotification) -> Void

    var body: some ToolbarContent {
      // Leading in every detail state so history stays reachable while a worktree loads.
      ToolbarItem(placement: .navigation) {
        WorktreeHistoryToolbarButtonsHost(repositoriesStore: repositoriesStore)
      }

      if showsToolbarPlaceholder {
        ToolbarPlaceholderContent(scheme: scheme, includesStatusSkeleton: !showsLoadingWorktree)
        if showsLoadingWorktree {
          TrailingStatusToolbarContent(
            pullRequest: WorktreeDetailView.inspectorPullRequest(
              selectedWorktree: selectedWorktree,
              selectedRow: selectedRow
            ),
            repositoriesStore: repositoriesStore,
            terminalManager: terminalManager,
            inspectorPane: inspectorPane,
            inspectorPresented: inspectorPresented,
            onActivateInspector: { repositoriesStore.send(.toggleInspectorPane($0)) }
          )
        }
      } else if hasActiveWorktree, let selectedWorktree {
        let titleContent = WorktreeDetailView.makeToolbarTitleContent(
          selectedWorktree: selectedWorktree,
          selectedRow: selectedRow,
          repositories: repositories
        )
        // `runningScriptIDs` comes off the projected slice so an unrelated per-leaf
        // agent mutation on the focused row doesn't re-publish the toolbar.
        let toolbarState = WorktreeToolbarState(
          titleContent: titleContent,
          rootURL: selectedWorktree.repositoryRootURL,
          kind: WorktreeDetailView.toolbarKind(for: selectedWorktree, selectedRow: selectedRow),
          remoteOpenHost: selectedWorktree.host,
          remoteOpenPath: selectedWorktree.location.workingDirectoryPath,
          runningScriptIDs: Set(selectedRow?.runningScripts.ids ?? [])
        )
        WorktreeToolbarContent(
          store: store,
          scheme: scheme,
          toolbarState: toolbarState,
          terminalManager: terminalManager,
          repositoriesStore: repositoriesStore,
          inspectorPane: inspectorPane,
          inspectorPresented: inspectorPresented,
          onActivateInspector: { repositoriesStore.send(.toggleInspectorPane($0)) },
          onOpenWorktree: { store.send(.openWorktree($0)) },
          onOpenActionSelectionChanged: { store.send(.openActionSelectionChanged($0)) },
          onRevealInFinder: { store.send(.revealInFinder) },
          onSelectNotification: onSelectNotification,
          onRunScript: { store.send(.runScript) },
          onRunNamedScript: { store.send(.runNamedScript($0)) },
          onStopScript: { store.send(.stopScript($0)) },
          onStopRunScripts: { store.send(.stopRunScripts) },
          onManageRepoScripts: { store.send(.manageRepositoryScripts) },
          onManageGlobalScripts: { store.send(.settings(.setSelection(.scripts))) }
        )
      }
    }
  }

  fileprivate struct WorktreeToolbarContent: ToolbarContent {
    let store: StoreOf<AppFeature>
    /// Terminal-derived scheme for the `.navigation` item, whose detached host
    /// (`.sharedBackgroundVisibility(.hidden)`) ignores `window.appearance`.
    let scheme: ColorScheme
    let toolbarState: WorktreeToolbarState
    let terminalManager: WorktreeTerminalManager
    let repositoriesStore: StoreOf<RepositoriesFeature>?
    let inspectorPane: WorktreeInspectorPane
    let inspectorPresented: Bool
    let onActivateInspector: (WorktreeInspectorPane) -> Void
    let onOpenWorktree: (OpenWorktreeAction) -> Void
    let onOpenActionSelectionChanged: (OpenWorktreeAction) -> Void
    let onRevealInFinder: () -> Void
    let onSelectNotification: (Worktree.ID, WorktreeTerminalNotification) -> Void
    let onRunScript: () -> Void
    let onRunNamedScript: (ScriptDefinition) -> Void
    let onStopScript: (ScriptDefinition) -> Void
    let onStopRunScripts: () -> Void
    let onManageRepoScripts: () -> Void
    let onManageGlobalScripts: () -> Void
    @Shared(.settingsFile) private var settingsFile

    var body: some ToolbarContent {
      ToolbarItem(placement: .navigation) {
        TerminalSchemeHost(scheme: scheme) {
          WorktreeToolbarTitleView(content: toolbarState.titleContent)
            // `TerminalSchemeHost` re-hosts its content in a fresh
            // `NSHostingView`, which starts a new environment rather than
            // inheriting the window's. Publish the size inside the closure so it
            // travels with the content value.
            .appChromeTextSize(settingsFile.global.chromeTextSize)
        }
      }
      .sharedBackgroundVisibility(.hidden)

      ToolbarSpacer(.flexible)

      ToolbarItem {
        OpenMenuHost(
          store: store,
          remoteOpenHost: toolbarState.remoteOpenHost,
          remoteOpenPath: toolbarState.remoteOpenPath,
          onOpenWorktree: onOpenWorktree,
          onOpenActionSelectionChanged: onOpenActionSelectionChanged,
          onRevealInFinder: onRevealInFinder
        )
      }
      ToolbarSpacer(.fixed)

      ToolbarItem {
        ScriptMenuHost(
          store: store,
          rootURL: toolbarState.rootURL,
          runningScriptIDs: toolbarState.runningScriptIDs,
          onRunScript: onRunScript,
          onRunNamedScript: onRunNamedScript,
          onStopScript: onStopScript,
          onStopRunScripts: onStopRunScripts,
          onManageRepoScripts: onManageRepoScripts,
          onManageGlobalScripts: onManageGlobalScripts
        )
      }

      TrailingStatusToolbarContent(
        pullRequest: toolbarState.pullRequest,
        repositoriesStore: repositoriesStore,
        terminalManager: terminalManager,
        inspectorPane: inspectorPane,
        inspectorPresented: inspectorPresented,
        onActivateInspector: onActivateInspector
      )
    }
  }

  /// Trailing git + notifications status toggles, always real controls (never skeletons).
  fileprivate struct TrailingStatusToolbarContent: ToolbarContent {
    let pullRequest: ForgePullRequest?
    let repositoriesStore: StoreOf<RepositoriesFeature>?
    let terminalManager: WorktreeTerminalManager
    let inspectorPane: WorktreeInspectorPane
    let inspectorPresented: Bool
    let onActivateInspector: (WorktreeInspectorPane) -> Void

    var body: some ToolbarContent {
      ToolbarItemGroup {
        // Translucent chrome-tracking highlight (whiteish on a dark terminal);
        // full-opacity tint reads as a stark solid pill against the glass.
        let chromeForeground = terminalManager.chromeOverlayTint()
        let chromeTint = chromeForeground.opacity(0.2)
        WorktreeFilesToolbarButton(
          isSelected: inspectorPresented && inspectorPane == .files,
          tint: chromeTint,
          foreground: chromeForeground,
          onActivate: { onActivateInspector(.files) }
        )
        WorktreeGitStatusButton(
          pullRequest: pullRequest,
          isSelected: inspectorPresented && inspectorPane == .git,
          tint: chromeTint,
          foreground: chromeForeground,
          onActivate: { onActivateInspector(.git) }
        )
        ToolbarNotificationsButtonHost(
          repositoriesStore: repositoriesStore,
          isSelected: inspectorPresented && inspectorPane == .notifications,
          tint: chromeTint,
          foreground: chromeForeground,
          onActivate: { onActivateInspector(.notifications) }
        )
      }
    }
  }

  /// Toolbar back/forward host. Reads the worktree-history enablement in its own
  /// View body so the chevrons invalidate only this leaf when history changes.
  /// `repositoriesStore` is optional so previews can mount it without a `Store`.
  fileprivate struct WorktreeHistoryToolbarButtonsHost: View {
    let repositoriesStore: StoreOf<RepositoriesFeature>?

    var body: some View {
      if let repositoriesStore {
        WorktreeHistoryToolbarButtons(
          canGoBack: repositoriesStore.canNavigateWorktreeHistoryBackward,
          canGoForward: repositoriesStore.canNavigateWorktreeHistoryForward,
          onBack: { repositoriesStore.send(.worktreeHistoryBack) },
          onForward: { repositoriesStore.send(.worktreeHistoryForward) }
        )
      }
    }
  }

  /// Toolbar notification bell host. Reads `toolbarNotificationGroupsCache`
  /// itself so notification churn invalidates only this leaf. `repositoriesStore`
  /// is optional so previews can mount the host without booting a `Store`.
  fileprivate struct ToolbarNotificationsButtonHost: View {
    let repositoriesStore: StoreOf<RepositoriesFeature>?
    let isSelected: Bool
    let tint: Color
    let foreground: Color
    let onActivate: () -> Void

    var body: some View {
      if let repositoriesStore {
        let groups = repositoriesStore.toolbarNotificationGroupsCache
        let unreadCount = groups.flatMap(\.worktrees).reduce(0) { $0 + $1.unseenNotificationCount }
        WorktreeNotificationsToolbarButton(
          unreadCount: unreadCount,
          isSelected: isSelected,
          tint: tint,
          foreground: foreground,
          onActivate: onActivate
        )
      }
    }
  }

  static func makeToolbarTitleContent(
    selectedWorktree: Worktree,
    selectedRow: SelectedWorktreeSlice?,
    repositories: RepositoriesFeature.State,
    hideSubtitleOnMatch: Bool = true
  ) -> WorktreeToolbarTitleContent {
    let repositoryID = selectedRow?.repositoryID
    let repository = repositoryID.flatMap { repositories.repositories[id: $0] }
    let section = repositoryID.flatMap { repositories.sidebar.sections[$0] }
    let defaultName = repository?.name ?? selectedWorktree.repositoryRootURL.lastPathComponent
    let repositoryName = SidebarDisplayName.resolved(custom: section?.title, fallback: defaultName) ?? defaultName

    if selectedRow?.isFolder == true {
      // Folders use the per-row custom title (matches the sidebar's folder title position).
      let folderName =
        SidebarDisplayName.resolved(custom: selectedRow?.customTitle, fallback: repositoryName) ?? repositoryName
      return .folder(name: folderName, tint: selectedRow?.customTint, hostInfo: repository?.host?.displayAuthority)
    }

    let worktreeSubtitle: String? = {
      guard let selectedRow else { return nil }
      // Sole default worktree: nothing to disambiguate.
      if selectedRow.isMainWorktree,
        let repository,
        repository.worktrees.count == 1,
        !repositories.pendingWorktrees.contains(where: { $0.repositoryID == repository.id })
      {
        return nil
      }
      // Subtitle stays on the auto-derived disambiguator (sidebarDisplayName) so the chrome shows
      // identity context even when the user picked a custom title for the row.
      let worktreeName = selectedRow.sidebarDisplayName ?? "Default"
      let branchName = selectedWorktree.name
      let branchLastComponent = branchName.split(separator: "/").last.map(String.init) ?? branchName
      if hideSubtitleOnMatch, worktreeName == branchLastComponent { return nil }
      return worktreeName
    }()

    // Top text mirrors the sidebar title: custom override if set, else the literal branch name.
    // `branchName` stays on the real ref so VoiceOver announces "Branch <real-branch>" instead of
    // the user-typed override (which isn't a ref).
    let displayTitle =
      SidebarDisplayName.resolved(
        custom: selectedRow?.customTitle,
        fallback: selectedWorktree.name
      ) ?? selectedWorktree.name

    return .git(
      .init(
        displayTitle: displayTitle,
        branchName: selectedWorktree.name,
        repositoryName: repositoryName,
        repositoryColor: section?.color,
        worktreeSubtitle: worktreeSubtitle,
        worktreeTint: selectedRow?.customTint,
        accent: selectedRow?.accent ?? .default,
        rootURL: selectedWorktree.repositoryRootURL,
        hostInfo: repository?.host?.displayAuthority
      )
    )
  }

  fileprivate static func toolbarKind(
    for selectedWorktree: Worktree,
    selectedRow: SelectedWorktreeSlice?
  ) -> WorktreeToolbarState.Kind {
    guard selectedRow?.isFolder != true else { return .folder }
    guard let pullRequest = selectedRow?.pullRequest else {
      return .git(pullRequest: nil)
    }
    // Only surface the PR when its head branch matches the current
    // worktree, otherwise stale info sticks around after a rename
    // or branch switch.
    let matches = pullRequest.headRefName == nil || pullRequest.headRefName == selectedWorktree.name
    return .git(pullRequest: matches ? pullRequest : nil)
  }
}

private struct ToolbarPlaceholderContent: ToolbarContent {
  /// Terminal-derived scheme for the `.navigation` item, whose detached host
  /// (`.sharedBackgroundVisibility(.hidden)`) ignores `window.appearance`.
  let scheme: ColorScheme
  // Omit the git + bell skeletons while a worktree loads (the real toggles are
  // appended by the toolbar) so the group isn't doubled; cold boot keeps them.
  var includesStatusSkeleton: Bool = true

  @Shared(.settingsFile) private var settingsFile

  var body: some ToolbarContent {
    ToolbarItem(placement: .navigation) {
      TerminalSchemeHost(scheme: scheme) {
        Button {
        } label: {
          HStack(spacing: 6) {
            Image(systemName: "arrow.trianglehead.branch")
              .foregroundStyle(.secondary)
            Text("feature/branch")
          }
          .appFont(.headline)
        }
        .redacted(reason: .placeholder)
        .shimmer(isActive: true)
        // `TerminalSchemeHost` re-hosts in a fresh `NSHostingView`, so the size
        // must be published inside the closure to travel with the content.
        .appChromeTextSize(settingsFile.global.chromeTextSize)
      }
    }
    .sharedBackgroundVisibility(.hidden)

    ToolbarSpacer(.flexible)

    ToolbarItemGroup {
      Button {
      } label: {
        Image(systemName: "doc.text")
      }
      .redacted(reason: .placeholder)
      .shimmer(isActive: true)
    }
    ToolbarSpacer(.fixed)

    ToolbarItem {
      Button {
      } label: {
        Image(systemName: "play")
      }
      .redacted(reason: .placeholder)
      .shimmer(isActive: true)
    }

    if includesStatusSkeleton {
      ToolbarItemGroup {
        // Mirror the trailing inspector toggles (files + git status + notifications).
        Button {
        } label: {
          Image(systemName: "list.bullet")
        }
        .redacted(reason: .placeholder)
        .shimmer(isActive: true)
        Button {
        } label: {
          Image(systemName: "arrow.trianglehead.branch")
        }
        .redacted(reason: .placeholder)
        .shimmer(isActive: true)
        Button {
        } label: {
          Image(systemName: "bell")
        }
        .redacted(reason: .placeholder)
        .shimmer(isActive: true)
      }
    }
  }
}
