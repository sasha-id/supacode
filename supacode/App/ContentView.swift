//
//  ContentView.swift
//  supacode
//
//  Created by khoi on 20/1/26.
//

import ComposableArchitecture
import SupacodeSettingsShared
import SwiftUI
import UniformTypeIdentifiers

struct ContentView: View {
  @Bindable var store: StoreOf<AppFeature>
  @Bindable var repositoriesStore: StoreOf<RepositoriesFeature>
  let terminalManager: WorktreeTerminalManager
  @Environment(\.kitTheme) private var theme
  @Environment(GhosttyShortcutManager.self) private var ghosttyShortcuts
  @State private var leftSidebarVisibility: NavigationSplitViewVisibility = .all

  init(store: StoreOf<AppFeature>, terminalManager: WorktreeTerminalManager) {
    self.store = store
    repositoriesStore = store.scope(state: \.repositories, action: \.repositories)
    self.terminalManager = terminalManager
  }

  var body: some View {
    return NavigationSplitView(columnVisibility: $leftSidebarVisibility) {
      SidebarView(
        appStore: store, store: repositoriesStore, terminalManager: terminalManager, visibility: $leftSidebarVisibility
      )
      .navigationSplitViewColumnWidth(min: 220, ideal: 344, max: 480)
      // Only a hidden sidebar needs the system's button: the way back for the pointer.
      .toolbar(removing: leftSidebarVisibility == .detailOnly ? nil : .sidebarToggle)
      .background(theme.frame)
    } detail: {
      WorktreeDetailView(
        store: store, terminalManager: terminalManager, sidebarVisibility: $leftSidebarVisibility)
    }
    .navigationSplitViewStyle(.automatic)
    .disabled(!repositoriesStore.isInitialLoadComplete)
    .fileImporter(
      isPresented: $repositoriesStore.isOpenPanelPresented.sending(\.setOpenPanelPresented),
      allowedContentTypes: [.folder],
      allowsMultipleSelection: true
    ) { result in
      switch result {
      case .success(let urls):
        store.send(.repositories(.openRepositories(urls)))
      case .failure:
        store.send(
          .repositories(
            .showMessage(
              .failure(
                "Unable to open folders",
                detail: "Supacode could not read the selected folders."
              ))
          )
        )
      }
    }
    // An unanswered alert must not hold up a logout or shutdown.
    .dialogPreventsAppTermination(false)
    .sheet(
      item: $store.scope(state: \.deeplinkInputConfirmation, action: \.deeplinkInputConfirmation)
    ) { confirmationStore in
      DeeplinkInputConfirmationView(store: confirmationStore)
        // Each question is a new view, so that the button of the next one is off at first.
        .id(confirmationStore.timeoutToken)
    }
    .sheet(
      item: $repositoriesStore.scope(state: \.worktreeCreationPrompt, action: \.worktreeCreationPrompt)
    ) { promptStore in
      WorktreeCreationPromptView(store: promptStore)
    }
    .sheet(
      item: $repositoriesStore.scope(
        state: \.renameBranchPrompt,
        action: \.renameBranchPrompt
      )
    ) { renameStore in
      RenameBranchView(store: renameStore)
    }
    .modifier(QuestionSheets(appStore: store, store: repositoriesStore))
    .onChange(of: repositoriesStore.renaming != nil) { _, isRenaming in
      if isRenaming { leftSidebarVisibility = .all }
    }
    .onChange(of: repositoriesStore.groupsAtTop) { _, _ in
      // Here and not in the list, which is gone while the sidebar is hidden or shows the notifications.
      store.send(.repositories(.sidebarNestByBranchChanged), animation: .easeOut(duration: 0.2))
    }
    .focusedSceneAction(
      \.toggleLeftSidebarAction, enabled: true, token: leftSidebarVisibility == .detailOnly
    ) { toggleSidebar() }
    .focusedSceneAction(\.toggleNotificationsPaneAction, enabled: true) { toggleNotifications() }
    .focusedSceneAction(
      \.terminateAllTerminalSessionsAction,
      enabled: store.hasAnyTerminalSurface
    ) {
      store.send(.requestTerminateAllTerminalSessions)
    }
    .focusedSceneAction(
      \.revealInSidebarAction,
      enabled: repositoriesStore.selectedWorktreeID != nil
    ) {
      withAnimation(.easeOut(duration: 0.2)) {
        leftSidebarVisibility = .all
      }
      store.send(.repositories(.revealSelectedWorktreeInSidebar))
    }
    .focusedSceneAction(
      \.expandAllSidebarGroupsAction,
      enabled: !repositoriesStore.repositories.isEmpty
    ) {
      store.send(.repositories(.setAllSidebarGroupsExpanded(true)))
    }
    .focusedSceneAction(
      \.collapseAllSidebarGroupsAction,
      enabled: !repositoriesStore.repositories.isEmpty
    ) {
      store.send(.repositories(.setAllSidebarGroupsExpanded(false)))
    }
    .background {
      CommandPaletteOverlayHost(
        store: store,
        repositoriesStore: repositoriesStore,
        ghosttyShortcuts: ghosttyShortcuts,
        showNotifications: showNotifications
      )
    }
    .background(WindowTabbingDisabler())
    .background(WindowTintBackdrop(runtime: terminalManager.ghosttyRuntime))
    .background(WindowChromeObserver(runtime: terminalManager.ghosttyRuntime))
    .background(
      WindowTitleHost(
        repositoriesStore: repositoriesStore,
        terminalManager: terminalManager
      )
    )
    .background(OpenActionIconWarmHost(store: store))
  }

  private func toggleSidebar() {
    withAnimation(.easeOut(duration: 0.2)) {
      leftSidebarVisibility = leftSidebarVisibility == .detailOnly ? .all : .detailOnly
    }
  }

  /// In a hidden sidebar the notifications are not on screen, whatever its state says: it opens with them.
  private func toggleNotifications() {
    let isHidden = leftSidebarVisibility == .detailOnly
    if isHidden { toggleSidebar() }
    guard !isHidden || repositoriesStore.sidebarPane != .notifications else { return }
    repositoriesStore.send(.toggleNotificationsPane)
  }

  private func showNotifications() {
    guard leftSidebarVisibility == .detailOnly || repositoriesStore.sidebarPane != .notifications else { return }
    toggleNotifications()
  }
}

/// Every sheet of the window hangs on its root. From inside a column of the split view one with a background of its own
/// brings the system's window ground back behind the panes, tinted by the desktop, and leaves it there.
/// Apart from `ContentView.body` to keep it within the type-checker's limit.
private struct QuestionSheets: ViewModifier {
  @Bindable var appStore: StoreOf<AppFeature>
  @Bindable var store: StoreOf<RepositoriesFeature>

  func body(content: Content) -> some View {
    content
      .sheet(item: $appStore.scope(state: \.quitQuestion, action: \.quitQuestion)) {
        QuitQuestionView(store: $0)
      }
      .sheet(item: $store.scope(state: \.deletionQuestion, action: \.deletionQuestion)) {
        DeletionQuestionView(store: $0)
      }
      .sheet(item: $store.scope(state: \.archiveQuestion, action: \.archiveQuestion)) {
        ArchiveQuestionView(store: $0)
      }
      .sheet(item: $store.scope(state: \.removalQuestion, action: \.removalQuestion)) {
        RemoveRepositoryQuestionView(store: $0)
      }
      .sheet(item: $store.scope(state: \.pullRequestQuestion, action: \.pullRequestQuestion)) {
        PullRequestQuestionView(store: $0)
      }
      .sheet(item: $store.scope(state: \.remoteConnectionForm, action: \.remoteConnectionForm)) {
        RemoteConnectionFormView(store: $0)
      }
      .sheet(item: $store.scope(state: \.cloneRepositoryForm, action: \.cloneRepositoryForm)) {
        CloneRepositoryFormView(store: $0)
      }
      .background {
        CloseTabsQuestionHost(
          terminalsStore: appStore.scope(state: \.terminals, action: \.terminals), repositoriesStore: store)
      }
  }
}

/// Confines the `installedOpenActions` read so a resolved availability sweep
/// warms the icon cache off the main thread without invalidating ContentView.
private struct OpenActionIconWarmHost: View {
  let store: StoreOf<AppFeature>
  @Environment(OpenActionIconStore.self) private var iconStore: OpenActionIconStore?

  var body: some View {
    let installed = store.installedOpenActions
    return Color.clear
      .task(id: installed) {
        await iconStore?.warm(installed)
      }
  }
}

/// Builds the palette items in this view's body instead of `ContentView.body`
/// and drives the floating `CommandPalettePanel`. Per-row sidebar mutations
/// only invalidate this host, leaving ContentView's focused-value closures stable.
private struct CommandPaletteOverlayHost: View {
  let store: StoreOf<AppFeature>
  let repositoriesStore: StoreOf<RepositoriesFeature>
  let ghosttyShortcuts: GhosttyShortcutManager
  let showNotifications: () -> Void

  var body: some View {
    let paletteStore = store.scope(state: \.commandPalette, action: \.commandPalette)
    return CommandPalettePanelHost(
      store: paletteStore,
      // Closed, it must neither build the items nor observe what they are made of.
      items: paletteStore.isPresented
        ? CommandPaletteFeature.items(
          in: paletteStore.mode,
          from: repositoriesStore.state,
          ghosttyCommands: ghosttyShortcuts.commandPaletteEntries
        ) : .commands([]),
      isPresented: paletteStore.isPresented
    )
    .onChange(of: paletteStore.notificationsRequests) { showNotifications() }
  }
}

/// Hosts the `.navigationTitle` modifier so the title computation runs in
/// this view's body. `WindowTitle.compute` reads selection / sidebar.sections
/// fields. Confining the reads here keeps ContentView immune to title-only
/// invalidations from tab renames or section title edits.
private struct WindowTitleHost: View {
  let repositoriesStore: StoreOf<RepositoriesFeature>
  let terminalManager: WorktreeTerminalManager

  var body: some View {
    return Color.clear
      .navigationTitle(
        WindowTitle.compute(
          repositories: repositoriesStore.state,
          terminalManager: terminalManager
        )
      )
  }
}
