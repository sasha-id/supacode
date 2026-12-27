import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import OrderedCollections
import Testing

@testable import SupacodeSettingsFeature
@testable import SupacodeSettingsShared
@testable import supacode

@MainActor
struct AppFeatureSettingsSelectionTests {
  @Test func repositoriesChangedForwardsRepositorySummaries() async {
    let repository = Repository(
      id: "/tmp/repo",
      rootURL: URL(fileURLWithPath: "/tmp/repo"),
      name: "Repo",
      worktrees: []
    )
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: RepositoriesFeature.State(reconciledRepositories: [repository]),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    }

    await store.send(.repositories(.delegate(.repositoriesChanged([repository]))))
    await store.receive(\.settings.repositoriesChanged) {
      $0.settings.repositorySummaries = [
        SettingsRepositorySummary(id: repository.id.rawValue, name: repository.name)
      ]
    }
    await store.receive(\.commandPalette.pruneRecency)
  }

  /// A remote repo's id is a `remote:` key, not a path, so the summary must
  /// carry the real remote root URL, otherwise the settings pane keys per-repo
  /// settings off a bogus URL and the worktree never sees its scripts.
  @Test func repositoriesChangedForwardsRemoteSummaryWithRealRootURL() async {
    let config = TestRemoteRepo(
      host: RemoteHost(alias: "devbox"),
      remotePath: "/home/me/proj",
      displayName: "proj"
    )
    let repoID = RepositoriesFeature.remoteRepositoryID(for: config)
    let remote = Repository(
      id: repoID,
      rootURL: URL(fileURLWithPath: "/home/me/proj"),
      name: "proj",
      worktrees: [],
      isGitRepository: true,
      host: config.host
    )
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: RepositoriesFeature.State(reconciledRepositories: [remote]),
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    }

    await store.send(.repositories(.delegate(.repositoriesChanged([remote]))))
    await store.receive(\.settings.repositoriesChanged) {
      $0.settings.repositorySummaries = [
        SettingsRepositorySummary(
          id: repoID.rawValue,
          name: "proj",
          isGitRepository: true,
          host: config.host,
          rootURL: URL(fileURLWithPath: "/home/me/proj")
        )
      ]
    }
    await store.receive(\.commandPalette.pruneRecency)
  }

  /// A title given in the sidebar overrides the directory name in the
  /// settings sidebar, otherwise identically-named repos are
  /// indistinguishable there.
  @Test func repositoriesChangedResolvesCustomSidebarTitle() async {
    let repository = Repository(
      id: "/tmp/repo",
      rootURL: URL(fileURLWithPath: "/tmp/repo"),
      name: "repo",
      worktrees: []
    )
    var repositoriesState = RepositoriesFeature.State(reconciledRepositories: [repository])
    repositoriesState.$sidebar.withLock { sidebar in
      sidebar.sections[repository.id] = .init(title: "Backend")
    }
    // Production seeds every cache on the roster load; keep the state under
    // test consistent so the send below has no stale-cache diff.
    repositoriesState.applyPostReduceCacheRecomputes()
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositoriesState,
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    }

    await store.send(.repositories(.delegate(.repositoriesChanged([repository]))))
    await store.receive(\.settings.repositoriesChanged) {
      $0.settings.repositorySummaries = [
        SettingsRepositorySummary(id: repository.id.rawValue, name: "Backend")
      ]
    }
    await store.receive(\.commandPalette.pruneRecency)
  }

  /// Renaming never fires `repositoriesChanged`, so the
  /// summaries must be re-sent from the renaming itself, with the new title,
  /// since the sidebar write lands after AppFeature's handler runs.
  @Test func renamingRefreshesSummariesWithNewTitle() async {
    let repository = Repository(
      id: "/tmp/repo",
      rootURL: URL(fileURLWithPath: "/tmp/repo"),
      name: "repo",
      worktrees: []
    )
    var repositoriesState = RepositoriesFeature.State(reconciledRepositories: [repository])
    repositoriesState.applyPostReduceCacheRecomputes()
    var settingsState = SettingsFeature.State()
    settingsState.repositorySummaries = [
      SettingsRepositorySummary(id: repository.id.rawValue, name: repository.name)
    ]
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositoriesState,
        settings: settingsState
      )
    ) {
      AppFeature()
    }

    await store.send(.repositories(.commitRename("Backend", for: .repository(repository.id)))) {
      $0.repositories.$sidebar.withLock { $0.sections[repository.id, default: .init()].title = "Backend" }
      $0.repositories.reconcileSidebarForTesting()
    }
    await store.receive(\.settings.repositoriesChanged) {
      $0.settings.repositorySummaries = [
        SettingsRepositorySummary(id: repository.id.rawValue, name: "Backend")
      ]
    }
  }

  /// A folder (non-git) repo's custom title lives on its synthetic
  /// folder-worktree bucket item, not the section title; settings must read
  /// the same place the sidebar does.
  @Test func repositoriesChangedResolvesFolderTitleFromSyntheticItem() async {
    let repository = Repository(
      id: "/tmp/notes",
      rootURL: URL(fileURLWithPath: "/tmp/notes"),
      name: "notes",
      worktrees: [],
      isGitRepository: false
    )
    var repositoriesState = RepositoriesFeature.State(reconciledRepositories: [repository])
    repositoriesState.$sidebar.withLock { sidebar in
      sidebar.setCustomization(
        title: "Files",
        color: nil,
        worktree: WorktreeID(repository.id.rawValue),
        in: repository.id
      )
    }
    // Production seeds every cache on the roster load; keep the state under
    // test consistent so the send below has no stale-cache diff.
    repositoriesState.applyPostReduceCacheRecomputes()
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositoriesState,
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    }

    await store.send(.repositories(.delegate(.repositoriesChanged([repository]))))
    await store.receive(\.settings.repositoriesChanged) {
      $0.settings.repositorySummaries = [
        SettingsRepositorySummary(
          id: repository.id.rawValue,
          name: "Files",
          isGitRepository: false
        )
      ]
    }
    await store.receive(\.commandPalette.pruneRecency)
  }

  /// Renaming a folder goes through the worktree-appearance path, which never
  /// fires `repositoriesChanged`; the summaries must refresh from the save.
  @Test func folderAppearanceSaveRefreshesSummariesWithNewTitle() async {
    let repository = Repository(
      id: "/tmp/notes",
      rootURL: URL(fileURLWithPath: "/tmp/notes"),
      name: "notes",
      worktrees: [],
      isGitRepository: false
    )
    var repositoriesState = RepositoriesFeature.State(reconciledRepositories: [repository])
    repositoriesState.applyPostReduceCacheRecomputes()
    var settingsState = SettingsFeature.State()
    settingsState.repositorySummaries = [
      SettingsRepositorySummary(
        id: repository.id.rawValue,
        name: repository.name,
        isGitRepository: false
      )
    ]
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositoriesState,
        settings: settingsState
      )
    ) {
      AppFeature()
    }

    await store.send(
      .repositories(
        .setWorktreeAppearance(
          WorktreeID(repository.id.rawValue),
          repository.id,
          title: "Files",
          color: nil
        )
      )
    ) {
      $0.repositories.$sidebar.withLock { sidebar in
        sidebar.setCustomization(
          title: "Files",
          color: nil,
          worktree: WorktreeID(repository.id.rawValue),
          in: repository.id
        )
      }
      $0.repositories.reconcileSidebarForTesting()
    }
    await store.receive(\.settings.repositoriesChanged) {
      $0.settings.repositorySummaries = [
        SettingsRepositorySummary(
          id: repository.id.rawValue,
          name: "Files",
          isGitRepository: false
        )
      ]
    }
  }

  /// A folder is renamed through its row; pin that arm, which has no
  /// repository title of its own.
  @Test func folderRenamingRefreshesSummariesWithNewTitle() async {
    let rootURL = URL(fileURLWithPath: "/tmp/notes")
    let rowID = Repository.folderWorktreeID(for: rootURL)
    let repository = Repository(
      id: "/tmp/notes",
      rootURL: rootURL,
      name: "notes",
      worktrees: [
        Worktree(id: rowID, name: "notes", detail: "", workingDirectory: rootURL, repositoryRootURL: rootURL)
      ],
      isGitRepository: false
    )
    var repositoriesState = RepositoriesFeature.State(reconciledRepositories: [repository])
    repositoriesState.applyPostReduceCacheRecomputes()
    var settingsState = SettingsFeature.State()
    settingsState.repositorySummaries = [
      SettingsRepositorySummary(
        id: repository.id.rawValue,
        name: repository.name,
        isGitRepository: false
      )
    ]
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositoriesState,
        settings: settingsState
      )
    ) {
      AppFeature()
    }

    await store.send(.repositories(.commitRename("Files", for: .worktree(rowID, repository.id)))) {
      $0.repositories.$sidebar.withLock {
        $0.setCustomization(title: "Files", color: nil, worktree: rowID, in: repository.id)
      }
      $0.repositories.reconcileSidebarForTesting()
    }
    await store.receive(\.settings.repositoriesChanged) {
      $0.settings.repositorySummaries = [
        SettingsRepositorySummary(
          id: repository.id.rawValue,
          name: "Files",
          isGitRepository: false
        )
      ]
    }
  }

  /// A repository's colour shows in settings, and renaming it afterwards keeps the colour there.
  @Test func aColourReachesTheSummariesAndRenamingKeepsIt() async {
    let repository = Repository(
      id: "/tmp/repo", rootURL: URL(fileURLWithPath: "/tmp/repo"), name: "repo", worktrees: [])
    var repositoriesState = RepositoriesFeature.State(reconciledRepositories: [repository])
    repositoriesState.applyPostReduceCacheRecomputes()
    let store = TestStore(
      initialState: AppFeature.State(repositories: repositoriesState, settings: SettingsFeature.State())
    ) {
      AppFeature()
    }
    store.exhaustivity = .off

    await store.send(.repositories(.setColor(.blue, worktrees: [], repositoryID: repository.id)))
    await store.receive(\.settings.repositoriesChanged)
    #expect(store.state.settings.repositorySummaries.map(\.color) == [.blue])

    await store.send(.repositories(.commitRename("Atlas", for: .repository(repository.id))))
    await store.receive(\.settings.repositoriesChanged)
    #expect(store.state.settings.repositorySummaries.map(\.name) == ["Atlas"])
    #expect(store.state.settings.repositorySummaries.map(\.color) == [.blue])
  }

  /// Git worktree renames never surface in settings, so the appearance path
  /// must not re-send summaries for them.
  @Test func gitWorktreeAppearanceSaveDoesNotResendSummaries() async {
    let worktree = Worktree(
      id: WorktreeID("/tmp/repo/main"),
      name: "main",
      detail: "detail",
      workingDirectory: URL(fileURLWithPath: "/tmp/repo"),
      repositoryRootURL: URL(fileURLWithPath: "/tmp/repo")
    )
    let repository = Repository(
      id: "/tmp/repo",
      rootURL: URL(fileURLWithPath: "/tmp/repo"),
      name: "repo",
      worktrees: [worktree]
    )
    var repositoriesState = RepositoriesFeature.State(reconciledRepositories: [repository])
    repositoriesState.applyPostReduceCacheRecomputes()
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: repositoriesState,
        settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    }

    await store.send(
      .repositories(
        .setWorktreeAppearance(worktree.id, repository.id, title: "Feature X", color: nil)
      )
    ) {
      $0.repositories.$sidebar.withLock { sidebar in
        sidebar.setCustomization(
          title: "Feature X",
          color: nil,
          worktree: worktree.id,
          in: repository.id
        )
      }
      $0.repositories.reconcileSidebarForTesting()
    }
    // No `.settings(.repositoriesChanged(...))` follows: the TestStore fails
    // at scope completion if an action went un-received.
  }

  /// Settings list the repositories as the sidebar does, also after dragging one or sorting by name.
  @Test(.dependencies) func repositoriesStandInTheOrderOfTheSidebar() async {
    let repositories = ["zebra", "apple", "mango"].map { name in
      Repository(
        id: RepositoryID("/tmp/\(name)"), rootURL: URL(fileURLWithPath: "/tmp/\(name)"), name: name, worktrees: [])
    }
    @Shared(.sidebarSectionSort) var sort
    $sort.withLock { $0 = .manual }
    let store = TestStore(
      initialState: AppFeature.State(
        repositories: RepositoriesFeature.State(reconciledRepositories: repositories), settings: SettingsFeature.State()
      )
    ) {
      AppFeature()
    }
    store.exhaustivity = .off
    func names() -> [String] { store.state.settings.repositorySummaries.map(\.name) }

    await store.send(.repositories(.delegate(.repositoriesChanged(.init(uniqueElements: repositories)))))
    await store.receive(\.settings.repositoriesChanged)
    #expect(names() == ["zebra", "apple", "mango"])

    await store.send(.repositories(.repositoriesMoved([2], 0)))
    await store.receive(\.settings.repositoriesChanged)
    #expect(names() == ["mango", "zebra", "apple"])

    $sort.withLock { $0 = .alphabetical }
    await store.send(.repositories(.sidebarSectionSortChanged))
    await store.receive(\.settings.repositoriesChanged)
    #expect(names() == ["apple", "mango", "zebra"])

    await store.send(.repositories(.commitRename("Aaa", for: .repository("/tmp/zebra"))))
    await store.receive(\.settings.repositoriesChanged)
    #expect(names() == ["Aaa", "apple", "mango"])
  }

  /// Sections were renamed; links and commands written before still open them.
  @Test(.dependencies) func oldLinksStillOpen() async throws {
    let sections: [(String, SettingsSection)] = [
      ("developer", .developer), ("codingAgents", .developer), ("github", .forges), ("forges", .forges),
    ]
    for (name, section) in sections {
      let url = try #require(URL(string: "supacode://settings/\(name)"))
      let deeplink = try #require(DeeplinkClient.liveValue.parse(url))
      var repositories = RepositoriesFeature.State(reconciledRepositories: [])
      repositories.isInitialLoadComplete = true
      let store = TestStore(
        initialState: AppFeature.State(repositories: repositories, settings: SettingsFeature.State())
      ) {
        AppFeature()
      }
      store.exhaustivity = .off
      await store.send(.deeplink(deeplink))
      await store.receive(\.settings.setSelection)
      #expect(store.state.settings.selection == section)
    }
  }
}
