import ComposableArchitecture
import CustomDump
import Foundation
import IdentifiedCollections
import OrderedCollections
import Sharing
import SupacodeSettingsShared
import Testing

@testable import supacode

@MainActor
struct CommandPaletteFeatureTests {
  @Test func commandPaletteItems_onlyGlobalWhenEmpty() {
    let items = CommandPaletteFeature.commandPaletteItems(from: RepositoriesFeature.State())
    var expectedIDs = [
      "global.open-settings",
      "global.open-repository",
      "global.add-remote-repository",
      "global.new-worktree",
      "global.refresh-worktrees",
      "global.view-archived-worktrees",
    ]
    #if DEBUG
      expectedIDs.append(contentsOf: [
        "debug.toast.inProgress",
        "debug.toast.success",
      ])
    #endif
    expectNoDifference(items.map(\.id), expectedIDs)
  }

  @Test func commandPaletteItems_includeGhosttyCommandsWhenWorktreeSelected() {
    let rootPath = "/tmp/repo"
    let worktree = makeWorktree(id: rootPath, name: "repo", repoRoot: rootPath)
    let repository = makeRepository(rootPath: rootPath, name: "Repo", worktrees: [worktree])
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.selection = .worktree(worktree.id)

    let items = CommandPaletteFeature.commandPaletteItems(
      from: state,
      ghosttyCommands: [
        GhosttyCommand(
          title: "Reload Configuration",
          description: "Reload the configuration file.",
          action: "reload_config",
          actionKey: "reload_config"
        ),
        // Topology entries are replaced by the app's own layout commands.
        GhosttyCommand(
          title: "Focus Split Right",
          description: "Focus the split to the right.",
          action: "goto_split:right",
          actionKey: "goto_split"
        ),
      ]
    )

    let ghosttyItem = items.first {
      if case .ghosttyCommand(let action) = $0.kind {
        return action == "reload_config"
      }
      return false
    }
    #expect(ghosttyItem?.title == "Reload Configuration")
    #expect(ghosttyItem?.subtitle == "Reload the configuration file.")

    let topologyItem = items.first {
      if case .ghosttyCommand(let action) = $0.kind {
        return action == "goto_split:right"
      }
      return false
    }
    #expect(topologyItem == nil)

    let splitItem = items.first { $0.kind == .layoutCommand(.splitRight) }
    #expect(splitItem?.title == "Split Right")
  }

  @Test func commandPaletteItems_includesRenameBranchOnlyForSelectedWorktree() {
    let rootPath = "/tmp/repo-rename"
    let main = makeWorktree(id: "\(rootPath)/main", name: "main", repoRoot: rootPath)
    let feature = makeWorktree(
      id: "\(rootPath)/feature",
      name: "feature/old",
      repoRoot: rootPath
    )
    let other = makeWorktree(
      id: "\(rootPath)/other",
      name: "other",
      repoRoot: rootPath
    )
    let repository = makeRepository(
      rootPath: rootPath,
      name: "Repo",
      worktrees: [main, feature, other]
    )
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.selection = .worktree(feature.id)

    let items = CommandPaletteFeature.commandPaletteItems(from: state)
    let renameItems = items.filter {
      if case .renameBranch = $0.kind { return true }
      return false
    }
    #expect(renameItems.count == 1)
    #expect(renameItems.first?.id == "worktree.\(feature.id).rename-branch")
    #expect(renameItems.first?.title == "Rename Branch")
    #expect(renameItems.first?.subtitle == "Repo · feature/old")
  }

  @Test func commandPaletteItems_omitsRenameBranchForDetachedHeadSelection() {
    let rootPath = "/tmp/repo-rename-detached"
    let main = makeWorktree(id: rootPath, name: "main", repoRoot: rootPath)
    let detached = Worktree(
      id: WorktreeID("\(rootPath)/dt"),
      name: "dt",
      detail: "dt",
      workingDirectory: URL(fileURLWithPath: "\(rootPath)/dt"),
      repositoryRootURL: URL(fileURLWithPath: rootPath),
      isAttached: false
    )
    let repository = makeRepository(rootPath: rootPath, name: "Repo", worktrees: [main, detached])
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.selection = .worktree(detached.id)

    let items = CommandPaletteFeature.commandPaletteItems(from: state)
    #expect(
      items.contains {
        if case .renameBranch = $0.kind { return true }
        return false
      } == false
    )
  }

  @Test func commandPaletteItems_includesRenameBranchForMainWorktreeSelection() {
    let rootPath = "/tmp/repo-rename-main"
    // The main worktree is identified by `workingDirectory == repositoryRootURL`,
    // so the row must live at the repo root for `isMainWorktree` to be true.
    let main = makeWorktree(id: rootPath, name: "main", repoRoot: rootPath)
    let repository = makeRepository(rootPath: rootPath, name: "Repo", worktrees: [main])
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.selection = .worktree(main.id)

    let items = CommandPaletteFeature.commandPaletteItems(from: state)
    #expect(
      items.contains {
        if case .renameBranch = $0.kind { return true }
        return false
      }
    )
  }

  @Test func commandPaletteItems_customizeAppearanceForNonMainWorktreeOffersRowAndRepository() {
    let rootPath = "/tmp/repo-customize"
    let main = makeWorktree(id: rootPath, name: "main", repoRoot: rootPath)
    let feature = makeWorktree(
      id: "\(rootPath)/feature",
      name: "feature/new",
      repoRoot: rootPath
    )
    let repository = makeRepository(rootPath: rootPath, name: "Repo", worktrees: [main, feature])
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    // The row and section carry custom titles / tints; the palette subtitles
    // must echo what the sidebar shows.
    state.sidebarItems[id: feature.id]?.customTitle = "Cool Branch"
    state.sidebarItems[id: feature.id]?.customTint = .purple
    state.$sidebar.withLock { sidebar in
      var section = sidebar.sections[repository.id] ?? .init()
      section.title = "Pretty Repo"
      section.color = .teal
      sidebar.sections[repository.id] = section
    }
    state.selection = .worktree(feature.id)

    let items = CommandPaletteFeature.commandPaletteItems(from: state)
    let worktreeCustomize = items.first {
      if case .customizeWorktreeAppearance = $0.kind { return true }
      return false
    }
    #expect(worktreeCustomize?.id == "worktree.\(feature.id).customize-appearance")
    #expect(worktreeCustomize?.title == "Customize Appearance")
    #expect(worktreeCustomize?.subtitle == "Cool Branch")
    #expect(worktreeCustomize?.subtitleTint == .purple)
    // A worktree selection also offers repository-level customization.
    let repositoryCustomize = items.first {
      if case .customizeRepositoryAppearance = $0.kind { return true }
      return false
    }
    #expect(repositoryCustomize?.id == "repository.\(repository.id).customize-appearance")
    #expect(repositoryCustomize?.title == "Customize Repository Appearance")
    #expect(repositoryCustomize?.subtitle == "Pretty Repo")
    #expect(repositoryCustomize?.subtitleTint == .teal)
  }

  @Test func commandPaletteItems_customizeAppearanceForMainWorktreeTargetsRepositoryOnly() {
    let rootPath = "/tmp/repo-customize-main"
    // Main worktree lives at the repo root (`workingDirectory == repositoryRootURL`).
    let main = makeWorktree(id: rootPath, name: "main", repoRoot: rootPath)
    let repository = makeRepository(rootPath: rootPath, name: "Repo", worktrees: [main])
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.selection = .worktree(main.id)

    let items = CommandPaletteFeature.commandPaletteItems(from: state)
    let repositoryCustomize = items.first {
      if case .customizeRepositoryAppearance = $0.kind { return true }
      return false
    }
    #expect(repositoryCustomize?.id == "repository.\(repository.id).customize-appearance")
    #expect(repositoryCustomize?.title == "Customize Repository Appearance")
    #expect(repositoryCustomize?.subtitle == "Repo")
    // A main-worktree selection never offers per-row customization.
    #expect(
      items.contains {
        if case .customizeWorktreeAppearance = $0.kind { return true }
        return false
      } == false
    )
  }

  @Test func commandPaletteItems_customizeAppearanceForFolderRowTargetsRowOnly() {
    let folderURL = URL(fileURLWithPath: "/tmp/my-folder")
    let folderID = Repository.folderWorktreeID(for: folderURL)
    let folderRepo = Repository(
      id: RepositoryID(folderURL.path(percentEncoded: false)),
      rootURL: folderURL,
      name: "my-folder",
      worktrees: IdentifiedArray(uniqueElements: [
        Worktree(
          id: folderID,
          name: "my-folder",
          detail: "",
          workingDirectory: folderURL,
          repositoryRootURL: folderURL
        )
      ]),
      isGitRepository: false
    )
    var state = RepositoriesFeature.State(reconciledRepositories: [folderRepo])
    // A folder's custom name / color live on the sidebar section.
    state.$sidebar.withLock { sidebar in
      var section = sidebar.sections[folderRepo.id] ?? .init()
      section.title = "Design Docs"
      section.color = .orange
      sidebar.sections[folderRepo.id] = section
    }
    state.selection = .worktree(folderID)

    let items = CommandPaletteFeature.commandPaletteItems(from: state)
    let customize = items.first {
      if case .customizeWorktreeAppearance = $0.kind { return true }
      return false
    }
    #expect(customize?.id == "worktree.\(folderID).customize-appearance")
    #expect(customize?.title == "Customize Appearance")
    #expect(customize?.subtitle == "Design Docs")
    #expect(customize?.subtitleTint == .orange)
    // Folder repos have no section header, so never a repository-level entry.
    #expect(
      items.contains {
        if case .customizeRepositoryAppearance = $0.kind { return true }
        return false
      } == false
    )
  }

  @Test func commandPaletteItems_customizeAppearanceFolderPrefersRowOverStaleSection() {
    let folderURL = URL(fileURLWithPath: "/tmp/row-folder")
    let folderID = Repository.folderWorktreeID(for: folderURL)
    let folderRepo = Repository(
      id: RepositoryID(folderURL.path(percentEncoded: false)),
      rootURL: folderURL,
      name: "row-folder",
      worktrees: IdentifiedArray(uniqueElements: [
        Worktree(
          id: folderID,
          name: "row-folder",
          detail: "",
          workingDirectory: folderURL,
          repositoryRootURL: folderURL
        )
      ]),
      isGitRepository: false
    )
    var state = RepositoriesFeature.State(reconciledRepositories: [folderRepo])
    // The loaded folder row (and the customization sheet) read the per-row
    // bucket, so it wins over a stale legacy section value.
    state.$sidebar.withLock { sidebar in
      var section = sidebar.sections[folderRepo.id] ?? .init()
      section.title = "Stale"
      section.color = .red
      sidebar.sections[folderRepo.id] = section
    }
    state.sidebarItems[id: folderID]?.customTitle = "Notes"
    state.sidebarItems[id: folderID]?.customTint = .green
    state.selection = .worktree(folderID)

    let items = CommandPaletteFeature.commandPaletteItems(from: state)
    let customize = items.first {
      if case .customizeWorktreeAppearance = $0.kind { return true }
      return false
    }
    #expect(customize?.subtitle == "Notes")
    #expect(customize?.subtitleTint == .green)
  }

  @Test func commandPaletteItems_omitsCustomizeAppearanceWithoutSelection() {
    let rootPath = "/tmp/repo-customize-none"
    let main = makeWorktree(id: rootPath, name: "main", repoRoot: rootPath)
    let repository = makeRepository(rootPath: rootPath, name: "Repo", worktrees: [main])
    let items = CommandPaletteFeature.commandPaletteItems(
      from: RepositoriesFeature.State(reconciledRepositories: [repository])
    )
    #expect(
      items.contains {
        switch $0.kind {
        case .customizeRepositoryAppearance, .customizeWorktreeAppearance: true
        default: false
        }
      } == false
    )
  }

  @Test func commandPaletteItems_omitGhosttyCommandsWithoutSelectedWorktree() {
    let items = CommandPaletteFeature.commandPaletteItems(
      from: RepositoriesFeature.State(),
      ghosttyCommands: [
        GhosttyCommand(
          title: "Focus Split Right",
          description: "",
          action: "goto_split:right",
          actionKey: "goto_split"
        )
      ]
    )

    #expect(
      items.contains {
        if case .ghosttyCommand = $0.kind {
          return true
        }
        return false
      } == false
    )
  }

  @Test func emptyQueryHidesGhosttyCommands() {
    let ghosttyItem = CommandPaletteItem(
      id: "ghostty.goto_split:right|Focus Split Right",
      title: "Focus Split Right",
      subtitle: nil,
      kind: .ghosttyCommand("goto_split:right")
    )
    let prAction = CommandPaletteItem(
      id: "pr.open",
      title: "Open PR on GitHub",
      subtitle: "PR title",
      kind: .openPullRequest("wt-1"),
      priorityTier: 2
    )

    let result = CommandPaletteFeature.filterItems(
      items: [ghosttyItem, prAction],
      query: ""
    )

    #expect(!result.contains { $0.id == ghosttyItem.id })
    #expect(result.contains { $0.id == prAction.id })
  }

  @Test func commandPaletteItems_omitsSubActionsForMainWorktree() {
    let rootPath = "/tmp/repo"
    let main = makeWorktree(
      id: rootPath,
      name: "repo",
      detail: "main",
      repoRoot: rootPath,
      workingDirectory: rootPath
    )
    let repository = makeRepository(rootPath: rootPath, name: "Repo", worktrees: [main])
    let items = CommandPaletteFeature.commandPaletteItems(
      from: RepositoriesFeature.State(reconciledRepositories: [repository])
    )

    #expect(
      items.contains {
        if case .removeWorktree = $0.kind {
          return true
        }
        return false
      } == false
    )
    #expect(
      items.contains {
        if case .archiveWorktree = $0.kind {
          return true
        }
        return false
      } == false
    )
  }

  @Test func commandPaletteItems_omitsSubActionsForNonMainWorktree() {
    let rootPath = "/tmp/repo"
    let main = makeWorktree(
      id: rootPath,
      name: "repo",
      detail: "main",
      repoRoot: rootPath,
      workingDirectory: rootPath
    )
    let feature = makeWorktree(
      id: "\(rootPath)/wt-feature",
      name: "feature",
      detail: "feature",
      repoRoot: rootPath
    )
    let repository = makeRepository(rootPath: rootPath, name: "Repo", worktrees: [main, feature])
    let items = CommandPaletteFeature.commandPaletteItems(
      from: RepositoriesFeature.State(reconciledRepositories: [repository])
    )

    #expect(
      items.contains {
        if case .removeWorktree = $0.kind {
          return true
        }
        return false
      } == false
    )
    #expect(
      items.contains {
        if case .archiveWorktree = $0.kind {
          return true
        }
        return false
      } == false
    )
  }

  @Test func showsGlobalItemsWhenQueryEmpty() {
    let openSettings = CommandPaletteItem(
      id: "global.open-settings",
      title: "Open Settings",
      subtitle: nil,
      kind: .openSettings
    )
    let newWorktree = CommandPaletteItem(
      id: "global.new-worktree",
      title: "New Worktree",
      subtitle: nil,
      kind: .newWorktree
    )
    let selectFox = CommandPaletteItem(
      id: "worktree.fox.select",
      title: "Repo / fox",
      subtitle: "main",
      kind: .archiveWorktree("wt-fox", "repo")
    )
    let archiveFox = CommandPaletteItem(
      id: "worktree.fox.archive",
      title: "Repo / fox",
      subtitle: "Archive Worktree - main",
      kind: .archiveWorktree("wt-fox", "repo-fox")
    )
    let removeFox = CommandPaletteItem(
      id: "worktree.fox.remove",
      title: "Repo / fox",
      subtitle: "Remove Worktree - main",
      kind: .removeWorktree("wt-fox", "repo-fox")
    )

    expectNoDifference(
      CommandPaletteFeature.filterItems(
        items: [openSettings, newWorktree, selectFox, archiveFox, removeFox],
        query: ""
      ),
      []
    )
  }

  @Test func queryKeepsSelectionWhenEmpty() async {
    var state = CommandPaletteFeature.State()
    state.query = "fox"
    state.selectedIndex = 1
    let store = TestStore(initialState: state) {
      CommandPaletteFeature()
    }

    await store.send(.binding(.set(\.query, ""))) {
      $0.query = ""
      $0.selectedIndex = 1
    }
  }

  @Test func queryRanksByFuzzyScoreAcrossAllItems() {
    let openSettings = CommandPaletteItem(
      id: "global.open-settings",
      title: "Open Settings",
      subtitle: nil,
      kind: .openSettings
    )
    let selectSettings = CommandPaletteItem(
      id: "worktree.settings.select",
      title: "Repo / settings",
      subtitle: "main",
      kind: .archiveWorktree("wt-settings", "repo")
    )

    expectNoDifference(
      CommandPaletteFeature.filterItems(items: [selectSettings, openSettings], query: "set"),
      [selectSettings, openSettings]
    )
  }

  @Test func fuzzyRanksPrefixAndShorterLabelFirst() {
    let short = CommandPaletteItem(
      id: "worktree.set.select",
      title: "Set",
      subtitle: nil,
      kind: .archiveWorktree("wt-set", "repo")
    )
    let long = CommandPaletteItem(
      id: "worktree.settings.select",
      title: "Settings",
      subtitle: nil,
      kind: .archiveWorktree("wt-settings", "repo")
    )

    expectNoDifference(
      CommandPaletteFeature.filterItems(items: [long, short], query: "set"),
      [short, long]
    )
  }

  @Test func fuzzyMatchesSubtitleWhenLabelDoesNot() {
    let item = CommandPaletteItem(
      id: "worktree.fox.select",
      title: "Repo / fox",
      subtitle: "main",
      kind: .archiveWorktree("wt-fox", "repo")
    )

    expectNoDifference(
      CommandPaletteFeature.filterItems(items: [item], query: "main"),
      [item]
    )
  }

  @Test func fuzzyMatchesMultiplePieces() {
    let item = CommandPaletteItem(
      id: "worktree.fox.select",
      title: "Repo / fox",
      subtitle: "main",
      kind: .archiveWorktree("wt-fox", "repo")
    )

    expectNoDifference(
      CommandPaletteFeature.filterItems(items: [item], query: "repo main"),
      [item]
    )
  }

  @Test func directSubtitleMatchOutranksScatteredTitleMatch() {
    // The worktree-title + repo-subtitle split must not let a scattered fuzzy hit
    // on the worktree name bury a clean direct hit on the repo name. Query "main"
    // scatter-matches the title "mountain-trail" but exactly matches the repo
    // subtitle "main" of the other row — the direct repo hit must win.
    let scatteredTitle = CommandPaletteItem(
      id: "worktree.mountain",
      title: "mountain-trail",
      subtitle: "zzz",
      kind: .archiveWorktree("wt-mountain", "repo")
    )
    let directSubtitle = CommandPaletteItem(
      id: "worktree.feature",
      title: "feature-x",
      subtitle: "main",
      kind: .archiveWorktree("wt-feature", "repo")
    )

    expectNoDifference(
      CommandPaletteFeature.filterItems(items: [scatteredTitle, directSubtitle], query: "main"),
      [directSubtitle, scatteredTitle]
    )
  }

  @Test func contiguousSubstringOutranksScatteredSubsequence() {
    // A contiguous substring hit is a "direct" match and must beat a scattered
    // subsequence hit, even when the scattered one lands on separators/word
    // starts whose per-character bonuses would otherwise push it ahead.
    let scattered = CommandPaletteItem(
      id: "worktree.scattered",
      title: "a-zzz-b",
      subtitle: nil,
      kind: .archiveWorktree("wt-scattered", "repo")
    )
    let substring = CommandPaletteItem(
      id: "worktree.substring",
      title: "xab",
      subtitle: nil,
      kind: .archiveWorktree("wt-substring", "repo")
    )

    expectNoDifference(
      CommandPaletteFeature.filterItems(items: [scattered, substring], query: "ab"),
      [substring, scattered]
    )
  }

  @Test func commandPaletteDraftActionRanksFirst() {
    let rootPath = "/tmp/repo"
    let worktree = makeWorktree(id: "\(rootPath)/wt-draft", name: "draft", repoRoot: rootPath)
    let repository = makeRepository(rootPath: rootPath, name: "Repo", worktrees: [worktree])
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.selection = .worktree(worktree.id)
    state.setWorktreeInfoForTesting(id: worktree.id, pullRequest: makePullRequest(isDraft: true))

    let items = CommandPaletteFeature.commandPaletteItems(from: state)
    let ordered = CommandPaletteFeature.filterItems(items: items, query: "")
    #expect(ordered.first?.title == "Mark PR Ready for Review")
  }

  @Test func commandPaletteFailingActionRanksFirst() {
    let rootPath = "/tmp/repo"
    let worktree = makeWorktree(id: "\(rootPath)/wt-failing", name: "failing", repoRoot: rootPath)
    let repository = makeRepository(rootPath: rootPath, name: "Repo", worktrees: [worktree])
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.selection = .worktree(worktree.id)
    let failingCheck = ForgePullRequestStatusCheck(
      detailsUrl: "https://example.com/check/1",
      status: "COMPLETED",
      conclusion: "FAILURE",
      state: nil
    )
    state.setWorktreeInfoForTesting(
      id: worktree.id, pullRequest: makePullRequest(checks: [failingCheck])
    )

    let items = CommandPaletteFeature.commandPaletteItems(from: state)
    let ordered = CommandPaletteFeature.filterItems(items: items, query: "")
    #expect(ordered.first?.title == "Copy failing job URL")
  }

  @Test func commandPaletteFailingActionFallsBackToLogsWhenCheckURLMissing() {
    let rootPath = "/tmp/repo"
    let worktree = makeWorktree(id: "\(rootPath)/wt-failing", name: "failing", repoRoot: rootPath)
    let repository = makeRepository(rootPath: rootPath, name: "Repo", worktrees: [worktree])
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.selection = .worktree(worktree.id)
    let failingCheck = ForgePullRequestStatusCheck(
      status: "COMPLETED",
      conclusion: "FAILURE",
      state: nil
    )
    state.setWorktreeInfoForTesting(
      id: worktree.id, pullRequest: makePullRequest(checks: [failingCheck])
    )

    let items = CommandPaletteFeature.commandPaletteItems(from: state)
    let ordered = CommandPaletteFeature.filterItems(items: items, query: "")
    #expect(ordered.first?.title == "Copy CI Failure Logs")
  }

  @Test func commandPaletteListsMergeAndCloseOnlyOnceTyped() {
    let rootPath = "/tmp/repo"
    let worktree = makeWorktree(id: "\(rootPath)/wt-merge", name: "merge", repoRoot: rootPath)
    let repository = makeRepository(rootPath: rootPath, name: "Repo", worktrees: [worktree])
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.selection = .worktree(worktree.id)
    state.setWorktreeInfoForTesting(
      id: worktree.id,
      pullRequest: makePullRequest(mergeable: "MERGEABLE", mergeStateStatus: "CLEAN")
    )

    let items = CommandPaletteFeature.commandPaletteItems(from: state)
    let ordered = CommandPaletteFeature.filterItems(items: items, query: "")
    #expect(ordered.first?.title == "Open PR on GitHub")
    #expect(!ordered.contains { ["Merge PR", "Close PR"].contains($0.title) })
    #expect(CommandPaletteFeature.filterItems(items: items, query: "merge").first?.title == "Merge PR")
    #expect(CommandPaletteFeature.filterItems(items: items, query: "close").contains { $0.title == "Close PR" })
  }

  @Test func commandPaletteShowsCloseActionForOpenPullRequest() {
    let rootPath = "/tmp/repo"
    let worktree = makeWorktree(id: "\(rootPath)/wt-close", name: "close", repoRoot: rootPath)
    let repository = makeRepository(rootPath: rootPath, name: "Repo", worktrees: [worktree])
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.selection = .worktree(worktree.id)
    state.setWorktreeInfoForTesting(id: worktree.id, pullRequest: makePullRequest(state: .open))

    let items = CommandPaletteFeature.commandPaletteItems(from: state)
    let closeItem = items.first(where: { $0.title == "Close PR" })
    #expect(closeItem != nil)
    #expect(closeItem?.subtitle == "PR")
    if case .some(.closePullRequest(let closeWorktreeID)) = closeItem?.kind {
      #expect(closeWorktreeID == worktree.id)
    } else {
      Issue.record("Expected close pull request command palette action")
    }
  }

  @Test func commandPaletteDoesNotShowCloseActionForMergedPullRequest() {
    let rootPath = "/tmp/repo"
    let worktree = makeWorktree(id: "\(rootPath)/wt-merged", name: "merged", repoRoot: rootPath)
    let repository = makeRepository(rootPath: rootPath, name: "Repo", worktrees: [worktree])
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.selection = .worktree(worktree.id)
    state.setWorktreeInfoForTesting(id: worktree.id, pullRequest: makePullRequest(state: .merged))

    let items = CommandPaletteFeature.commandPaletteItems(from: state)
    #expect(!items.contains(where: { $0.title == "Close PR" }))
  }

  @Test func commandPaletteDoesNotShowMergeActionWhenBlocked() {
    let rootPath = "/tmp/repo"
    let worktree = makeWorktree(id: "\(rootPath)/wt-blocked", name: "blocked", repoRoot: rootPath)
    let repository = makeRepository(rootPath: rootPath, name: "Repo", worktrees: [worktree])
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.selection = .worktree(worktree.id)
    let failingCheck = ForgePullRequestStatusCheck(status: "COMPLETED", conclusion: "FAILURE", state: nil)
    state.setWorktreeInfoForTesting(
      id: worktree.id,
      pullRequest: makePullRequest(mergeable: "MERGEABLE", checks: [failingCheck])
    )

    let items = CommandPaletteFeature.commandPaletteItems(from: state)
    #expect(!items.contains(where: { $0.title == "Merge PR" }))
  }

  @Test func commandPaletteShowsMergeActionWhileMergeabilityIsChecking() {
    let rootPath = "/tmp/repo"
    let worktree = makeWorktree(id: "\(rootPath)/wt-checking", name: "checking", repoRoot: rootPath)
    let repository = makeRepository(rootPath: rootPath, name: "Repo", worktrees: [worktree])
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.selection = .worktree(worktree.id)
    state.setWorktreeInfoForTesting(
      id: worktree.id,
      pullRequest: makePullRequest(mergeable: "UNKNOWN", mergeStateStatus: "BLOCKED")
    )

    let items = CommandPaletteFeature.commandPaletteItems(from: state)
    #expect(items.contains(where: { $0.title == "Merge PR" }))
  }

  @Test func recencyBreaksFuzzyTiesWithinGroup() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let recent = CommandPaletteItem(
      id: "global.recent",
      title: "Open",
      subtitle: nil,
      kind: .openRepository
    )
    let older = CommandPaletteItem(
      id: "global.older",
      title: "Open",
      subtitle: nil,
      kind: .openSettings
    )
    let recency: [CommandPaletteItem.ID: TimeInterval] = [
      recent.id: now.timeIntervalSince1970 - 1 * 86_400,
      older.id: now.timeIntervalSince1970 - 10 * 86_400,
    ]

    expectNoDifference(
      CommandPaletteFeature.filterItems(
        items: [older, recent],
        query: "open",
        recencyByID: recency,
        now: now
      ),
      [recent, older]
    )
  }

  @Test func supacodeItemsBeatGhosttyItemsWhenScoresTie() {
    let supacodeItem = CommandPaletteItem(
      id: "global.open-settings",
      title: "Open Settings",
      subtitle: nil,
      kind: .openSettings
    )
    let ghosttyItem = CommandPaletteItem(
      id: "ghostty.open-settings|Open Settings",
      title: "Open Settings",
      subtitle: nil,
      kind: .ghosttyCommand("open_settings"),
      priorityTier: CommandPaletteItem.defaultPriorityTier + 100
    )

    expectNoDifference(
      CommandPaletteFeature.filterItems(
        items: [ghosttyItem, supacodeItem],
        query: "open settings"
      ),
      [supacodeItem, ghosttyItem]
    )
  }

  // MARK: - Unified Ranking Tests

  @Test func worktreeOutranksGlobalWhenBetterMatch() {
    let openSettings = CommandPaletteItem(
      id: "global.open-settings",
      title: "Open Settings",
      subtitle: nil,
      kind: .openSettings
    )
    let worktreeFox = CommandPaletteItem(
      id: "worktree.fox.select",
      title: "Repo / fox",
      subtitle: nil,
      kind: .archiveWorktree("wt-fox", "repo")
    )

    expectNoDifference(
      CommandPaletteFeature.filterItems(items: [openSettings, worktreeFox], query: "fox"),
      [worktreeFox]
    )
  }

  @Test func worktreeExactPrefixOutranksGlobalSubstringMatch() {
    let openSettings = CommandPaletteItem(
      id: "global.open-settings",
      title: "Open Settings",
      subtitle: nil,
      kind: .openSettings
    )
    let worktreeOpen = CommandPaletteItem(
      id: "worktree.open.select",
      title: "open",
      subtitle: nil,
      kind: .archiveWorktree("wt-open", "repo")
    )

    let result = CommandPaletteFeature.filterItems(
      items: [openSettings, worktreeOpen],
      query: "open"
    )
    #expect(result.first?.id == worktreeOpen.id)
  }

  @Test func globalAndWorktreeItemsInterleavedByScore() {
    let openRepo = CommandPaletteItem(
      id: "global.open-repository",
      title: "Open Repository",
      subtitle: nil,
      kind: .openRepository
    )
    let worktreeRepo = CommandPaletteItem(
      id: "worktree.repo.select",
      title: "repo",
      subtitle: nil,
      kind: .archiveWorktree("wt-repo", "repo")
    )
    let refreshWorktrees = CommandPaletteItem(
      id: "global.refresh-worktrees",
      title: "Refresh Worktrees",
      subtitle: nil,
      kind: .refreshWorktrees
    )

    let result = CommandPaletteFeature.filterItems(
      items: [openRepo, worktreeRepo, refreshWorktrees],
      query: "repo"
    )

    #expect(result.contains { $0.id == worktreeRepo.id })
    #expect(result.contains { $0.id == openRepo.id })
    #expect(!result.contains { $0.id == refreshWorktrees.id })
  }

  @Test func nonMatchingItemsExcludedRegardlessOfType() {
    let openSettings = CommandPaletteItem(
      id: "global.open-settings",
      title: "Open Settings",
      subtitle: nil,
      kind: .openSettings
    )
    let worktreeFox = CommandPaletteItem(
      id: "worktree.fox.select",
      title: "Repo / fox",
      subtitle: nil,
      kind: .archiveWorktree("wt-fox", "repo")
    )

    expectNoDifference(
      CommandPaletteFeature.filterItems(items: [openSettings, worktreeFox], query: "zzz"),
      []
    )
  }

  @Test func multipleWorktreesCanAppearBeforeGlobalItems() {
    let openSettings = CommandPaletteItem(
      id: "global.open-settings",
      title: "Open Settings",
      subtitle: nil,
      kind: .openSettings
    )
    let worktreeAlpha = CommandPaletteItem(
      id: "worktree.alpha.select",
      title: "set",
      subtitle: nil,
      kind: .archiveWorktree("wt-alpha", "repo")
    )
    let worktreeBeta = CommandPaletteItem(
      id: "worktree.beta.select",
      title: "sett",
      subtitle: nil,
      kind: .archiveWorktree("wt-beta", "repo")
    )

    let result = CommandPaletteFeature.filterItems(
      items: [openSettings, worktreeAlpha, worktreeBeta],
      query: "set"
    )

    #expect(result.count == 3)
    #expect(result[0].id == worktreeAlpha.id)
    #expect(result[1].id == worktreeBeta.id)
  }

  @Test func priorityTierBreaksTiesAcrossItemTypes() {
    let prAction = CommandPaletteItem(
      id: "pr.merge",
      title: "Merge PR",
      subtitle: "Ready",
      kind: .mergePullRequest("wt-1"),
      priorityTier: 0
    )
    let worktreeMerge = CommandPaletteItem(
      id: "worktree.merge.select",
      title: "Merge",
      subtitle: nil,
      kind: .archiveWorktree("wt-merge", "repo")
    )

    let result = CommandPaletteFeature.filterItems(
      items: [worktreeMerge, prAction],
      query: "merge"
    )

    #expect(result.count == 2)
    let prIndex = result.firstIndex { $0.id == prAction.id }!
    let wtIndex = result.firstIndex { $0.id == worktreeMerge.id }!
    #expect(wtIndex < prIndex)
  }

  @Test func recencyBreaksTiesAcrossItemTypes() {
    let now = Date(timeIntervalSince1970: 1_000_000)
    let globalItem = CommandPaletteItem(
      id: "global.open-settings",
      title: "Open Settings",
      subtitle: nil,
      kind: .openSettings
    )
    let worktreeItem = CommandPaletteItem(
      id: "worktree.settings.select",
      title: "Repo / settings",
      subtitle: nil,
      kind: .archiveWorktree("wt-settings", "repo")
    )
    let recency: [CommandPaletteItem.ID: TimeInterval] = [
      worktreeItem.id: now.timeIntervalSince1970 - 1 * 86_400,
      globalItem.id: now.timeIntervalSince1970 - 20 * 86_400,
    ]

    let result = CommandPaletteFeature.filterItems(
      items: [globalItem, worktreeItem],
      query: "settings",
      recencyByID: recency,
      now: now
    )

    #expect(result.first?.id == worktreeItem.id)
  }

  @Test func worktreeWithLabelMatchOutranksGlobalWithDescriptionMatch() {
    let globalItem = CommandPaletteItem(
      id: "global.pr.open",
      title: "Open PR on GitHub",
      subtitle: "deploy-fixes",
      kind: .openPullRequest("wt-1")
    )
    let worktreeItem = CommandPaletteItem(
      id: "worktree.deploy.select",
      title: "Repo / deploy-fixes",
      subtitle: nil,
      kind: .archiveWorktree("wt-deploy", "repo")
    )

    let result = CommandPaletteFeature.filterItems(
      items: [globalItem, worktreeItem],
      query: "deploy"
    )

    #expect(result.first?.id == worktreeItem.id)
  }

  @Test func shorterWorktreeLabelWinsOverLongerGlobalLabel() {
    let globalItem = CommandPaletteItem(
      id: "global.new-worktree",
      title: "New Worktree",
      subtitle: nil,
      kind: .newWorktree
    )
    let worktreeItem = CommandPaletteItem(
      id: "worktree.new.select",
      title: "new",
      subtitle: nil,
      kind: .archiveWorktree("wt-new", "repo")
    )

    let result = CommandPaletteFeature.filterItems(
      items: [globalItem, worktreeItem],
      query: "new"
    )

    #expect(result.first?.id == worktreeItem.id)
  }

  @Test func emptyQueryStillHidesRootActionsAndWorktrees() {
    let openSettings = CommandPaletteItem(
      id: "global.open-settings",
      title: "Open Settings",
      subtitle: nil,
      kind: .openSettings
    )
    let worktreeFox = CommandPaletteItem(
      id: "worktree.fox.select",
      title: "Repo / fox",
      subtitle: nil,
      kind: .archiveWorktree("wt-fox", "repo")
    )
    let prAction = CommandPaletteItem(
      id: "pr.open",
      title: "Open PR on GitHub",
      subtitle: "PR title",
      kind: .openPullRequest("wt-1"),
      priorityTier: 2
    )

    let result = CommandPaletteFeature.filterItems(
      items: [openSettings, worktreeFox, prAction],
      query: ""
    )

    #expect(!result.contains { $0.id == openSettings.id })
    #expect(!result.contains { $0.id == worktreeFox.id })
    #expect(result.contains { $0.id == prAction.id })
  }

  @Test func whitespaceOnlyQueryTreatedAsEmpty() {
    let openSettings = CommandPaletteItem(
      id: "global.open-settings",
      title: "Open Settings",
      subtitle: nil,
      kind: .openSettings
    )
    let worktreeFox = CommandPaletteItem(
      id: "worktree.fox.select",
      title: "Repo / fox",
      subtitle: nil,
      kind: .archiveWorktree("wt-fox", "repo")
    )

    let emptyResult = CommandPaletteFeature.filterItems(
      items: [openSettings, worktreeFox],
      query: ""
    )
    let whitespaceResult = CommandPaletteFeature.filterItems(
      items: [openSettings, worktreeFox],
      query: "   "
    )

    expectNoDifference(emptyResult, whitespaceResult)
  }

  @Test func inputOrderDoesNotAffectScoreBasedRanking() {
    let globalItem = CommandPaletteItem(
      id: "global.open-settings",
      title: "Open Settings",
      subtitle: nil,
      kind: .openSettings
    )
    let worktreeItem = CommandPaletteItem(
      id: "worktree.open.select",
      title: "open",
      subtitle: nil,
      kind: .archiveWorktree("wt-open", "repo")
    )

    let resultAB = CommandPaletteFeature.filterItems(
      items: [globalItem, worktreeItem],
      query: "open"
    )
    let resultBA = CommandPaletteFeature.filterItems(
      items: [worktreeItem, globalItem],
      query: "open"
    )

    #expect(resultAB.first?.id == resultBA.first?.id)
  }

  @Test func activateDispatchesDelegateAndUpdatesRecency() async {
    var state = CommandPaletteFeature.State()
    state.isPresented = true
    state.query = "bear"
    state.selectedIndex = 1
    let item = CommandPaletteItem(
      id: "global.open-repository",
      title: "Open Repository",
      subtitle: nil,
      kind: .openRepository
    )
    let store = TestStore(initialState: state) {
      CommandPaletteFeature()
    }
    let now = Date(timeIntervalSince1970: 1_234_567)
    store.dependencies.date = .constant(now)

    await store.send(.activateItem(item)) {
      $0.isPresented = false
      $0.query = ""
      $0.selectedIndex = nil
      $0.recencyByItemID[item.id] = now.timeIntervalSince1970
    }
    await store.receive(.delegate(.openRepository))
  }

  @Test func activateGhosttyCommandDispatchesDelegate() async {
    let now = Date(timeIntervalSince1970: 7_654_321)
    let item = CommandPaletteItem(
      id: "ghostty.goto_split:right|Focus Split Right",
      title: "Focus Split Right",
      subtitle: nil,
      kind: .ghosttyCommand("goto_split:right")
    )
    var state = CommandPaletteFeature.State()
    state.isPresented = true
    let store = TestStore(initialState: state) {
      CommandPaletteFeature()
    }
    store.dependencies.date = .constant(now)

    await store.send(.activateItem(item)) {
      $0.isPresented = false
      $0.query = ""
      $0.selectedIndex = nil
      $0.recencyByItemID[item.id] = now.timeIntervalSince1970
    }
    await store.receive(.delegate(.ghosttyCommand("goto_split:right")))
  }

  @Test func updateSelection_usesDefaultIndexWhenNoSelection() async {
    let store = TestStore(initialState: CommandPaletteFeature.State()) {
      CommandPaletteFeature()
    }

    // The project switcher hands a defaultIndex of 1 to skip its own
    // current-project row; with no prior selection the cursor lands there.
    await store.send(.updateSelection(itemsCount: 3, defaultIndex: 1)) {
      $0.selectedIndex = 1
    }
  }

  @Test func updateSelection_clampsDefaultIndexToLastRow() async {
    let store = TestStore(initialState: CommandPaletteFeature.State()) {
      CommandPaletteFeature()
    }

    // A defaultIndex past the end (e.g. a stale switcher list shrank to one
    // row) clamps to the last valid index rather than overrunning.
    await store.send(.updateSelection(itemsCount: 1, defaultIndex: 1)) {
      $0.selectedIndex = 0
    }
  }

  @Test func updateSelection_keepsExistingSelectionOverDefault() async {
    var state = CommandPaletteFeature.State()
    state.selectedIndex = 0
    let store = TestStore(initialState: state) {
      CommandPaletteFeature()
    }

    // An in-bounds existing selection wins; defaultIndex only seeds a nil
    // selection so arrow-key navigation isn't yanked back on every refresh.
    await store.send(.updateSelection(itemsCount: 3, defaultIndex: 1))
  }

  @Test func resetSelection_usesDefaultIndex() async {
    var state = CommandPaletteFeature.State()
    state.selectedIndex = 2
    let store = TestStore(initialState: state) {
      CommandPaletteFeature()
    }

    // resetSelection (fired on query change) snaps straight to defaultIndex.
    await store.send(.resetSelection(itemsCount: 3, defaultIndex: 1)) {
      $0.selectedIndex = 1
    }
  }

  // MARK: - Script items.

  @Test func commandPaletteItems_includesRunItemsForConfiguredScripts() {
    let rootPath = "/tmp/repo"
    let worktree = makeWorktree(id: rootPath, name: "repo", repoRoot: rootPath)
    let repository = makeRepository(rootPath: rootPath, name: "Repo", worktrees: [worktree])
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.selection = .worktree(worktree.id)

    let runDef = ScriptDefinition(kind: .run, command: "npm run dev")
    let testDef = ScriptDefinition(kind: .test, command: "npm test")

    let items = CommandPaletteFeature.commandPaletteItems(
      from: state,
      scripts: [runDef, testDef]
    )

    let runItem = items.first { $0.id == "script.\(runDef.id).run" }
    let testItem = items.first { $0.id == "script.\(testDef.id).run" }
    #expect(runItem?.title == "Run: Run")
    #expect(testItem?.title == "Run: Test")
  }

  @Test func commandPaletteItems_showsStopForRunningScripts() {
    let rootPath = "/tmp/repo"
    let worktree = makeWorktree(id: rootPath, name: "repo", repoRoot: rootPath)
    let repository = makeRepository(rootPath: rootPath, name: "Repo", worktrees: [worktree])
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.selection = .worktree(worktree.id)

    let definition = ScriptDefinition(kind: .run, command: "npm run dev")

    let items = CommandPaletteFeature.commandPaletteItems(
      from: state,
      scripts: [definition],
      runningScriptIDs: [definition.id]
    )

    let stopItem = items.first { $0.id == "script.\(definition.id).stop" }
    #expect(stopItem?.title == "Stop: Run")
    #expect(stopItem?.priorityTier == 0)
    // No run item should exist for a running script.
    let runItem = items.first { $0.id == "script.\(definition.id).run" }
    #expect(runItem == nil)
  }

  @Test func commandPaletteItems_surfacesEmptyCommandScriptsAsConfigure() {
    let rootPath = "/tmp/repo"
    let worktree = makeWorktree(id: rootPath, name: "repo", repoRoot: rootPath)
    let repository = makeRepository(rootPath: rootPath, name: "Repo", worktrees: [worktree])
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.selection = .worktree(worktree.id)

    let emptyDef = ScriptDefinition(kind: .run, command: "  ")
    let validDef = ScriptDefinition(kind: .test, command: "npm test")

    let items = CommandPaletteFeature.commandPaletteItems(
      from: state,
      scripts: [emptyDef, validDef]
    )

    let emptyItem = items.first { $0.id == "script.\(emptyDef.id).run" }
    #expect(emptyItem != nil)
    #expect(emptyItem?.title.hasPrefix("Configure:") == true)
    #expect(items.contains { $0.id == "script.\(validDef.id).run" })
  }

  @Test func commandPaletteItems_excludesScriptsWithoutSelectedWorktree() {
    let definition = ScriptDefinition(kind: .run, command: "npm run dev")
    let items = CommandPaletteFeature.commandPaletteItems(
      from: RepositoriesFeature.State(),
      scripts: [definition]
    )

    #expect(items.contains { $0.id == "script.\(definition.id).run" } == false)
  }

  @Test func recencyRetentionIDs_includesScriptIDs() {
    let definition = ScriptDefinition(kind: .run, command: "npm run dev")
    let ids = CommandPaletteFeature.recencyRetentionIDs(
      from: [],
      scripts: [definition]
    )

    #expect(ids.contains("script.\(definition.id).run"))
    #expect(ids.contains("script.\(definition.id).stop"))
  }

  @Test func items_dispatchByMode() {
    let wtMain = makeWorktree(id: "/tmp/repo/main", name: "main", repoRoot: "/tmp/repo")
    let wtOther = makeWorktree(id: "/tmp/other/wt", name: "wt", repoRoot: "/tmp/other")
    let repo = makeRepository(rootPath: "/tmp/repo", name: "Repo", worktrees: [wtMain])
    let other = makeRepository(rootPath: "/tmp/other", name: "Other", worktrees: [wtOther])
    let state = RepositoriesFeature.State(reconciledRepositories: [repo, other])

    let commands = CommandPaletteFeature.items(in: .commands, from: state)
    let switcher = CommandPaletteFeature.items(in: .worktreeSwitcher, from: state)

    #expect(commands == .commands(CommandPaletteFeature.commandPaletteItems(from: state)))
    // Only the states: the rows are fixed while the switcher is open.
    #expect(switcher == .worktrees([wtMain.id: .idle, wtOther.id: .idle]))
  }

  @Test func directSubtitleMatchBeatsScatteredTitleWhenTitleAlsoMatches() {
    // "main" scatter-matches "mountain-*" (m-a-i-n as a subsequence). The row whose
    // repo subtitle is exactly "main" must outrank the row that only scatter-matches
    // its title: a clean repo hit beats a fuzzy worktree hit even when both titles match.
    let subtitleHit = CommandPaletteItem(
      id: "worktree.x.select", title: "mountain-xyz", subtitle: "main", kind: .archiveWorktree("x", "repo")
    )
    let titleScatterOnly = CommandPaletteItem(
      id: "worktree.y.select", title: "mountain-abc", subtitle: "other", kind: .archiveWorktree("y", "repo")
    )
    let result = CommandPaletteFeature.filterItems(items: [titleScatterOnly, subtitleHit], query: "main")
    #expect(result.map(\.id) == ["worktree.x.select", "worktree.y.select"])
  }

  @Test func directSubstringBeatsScatteredMatchOnLongTarget() {
    // A direct substring hit outranks a scattered subsequence hit even when the
    // scattered hit is on a very long title, whose in-tier score is clamped so it
    // cannot bleed past the higher direct tier.
    let longScatter = CommandPaletteItem(
      id: "worktree.long.select",
      title: "abazzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzzc",
      subtitle: nil,
      kind: .archiveWorktree("long", "repo")
    )
    let directShort = CommandPaletteItem(
      id: "worktree.short.select", title: "xabc", subtitle: nil, kind: .archiveWorktree("short", "repo")
    )
    let result = CommandPaletteFeature.filterItems(items: [longScatter, directShort], query: "abc")
    #expect(result.first?.id == "worktree.short.select")
  }

  @Test func togglePresentInMode_sameModeWhilePresentedDismisses() async {
    let store = TestStore(
      initialState: CommandPaletteFeature.State(
        isPresented: true, mode: .worktreeSwitcher, query: "feat", selectedIndex: 2
      )
    ) {
      CommandPaletteFeature()
    }
    // Re-pressing the shortcut that opened the palette closes it, and the dismiss
    // delegate hands focus back to the terminal.
    await store.send(.togglePresentInMode(.worktreeSwitcher))
    await store.receive(\.setPresented) {
      $0.isPresented = false
      $0.mode = .commands
      $0.query = ""
      $0.selectedIndex = nil
    }
    await store.receive(\.delegate.dismissedWithoutSelection)
  }

  @Test func togglePresentInMode_switchingModeWhilePresentedResets() async {
    let store = TestStore(
      initialState: CommandPaletteFeature.State(
        isPresented: true, mode: .commands, query: "x", selectedIndex: 3
      )
    ) {
      CommandPaletteFeature()
    }
    // Switching mode while open clears the query and selection and swaps the surface.
    // No dismiss delegate: the panel stays key, so the terminal must not steal focus.
    await store.send(.togglePresentInMode(.worktreeSwitcher)) {
      $0.mode = .worktreeSwitcher
      $0.query = ""
      $0.selectedIndex = nil
    }
  }

  @Test func togglePresentInMode_userKeystrokeSequence() async {
    let store = TestStore(initialState: CommandPaletteFeature.State()) {
      CommandPaletteFeature()
    }
    // ⌘P opens the worktree switcher.
    await store.send(.togglePresentInMode(.worktreeSwitcher)) {
      $0.isPresented = true
      $0.mode = .worktreeSwitcher
    }
    // ⌘⇧P switches to the command palette without closing.
    await store.send(.togglePresentInMode(.commands)) {
      $0.mode = .commands
    }
    // ⌘⇧P again closes it.
    await store.send(.togglePresentInMode(.commands))
    await store.receive(\.setPresented) {
      $0.isPresented = false
    }
    await store.receive(\.delegate.dismissedWithoutSelection)
    // ⌘P reopens the worktree switcher.
    await store.send(.togglePresentInMode(.worktreeSwitcher)) {
      $0.isPresented = true
      $0.mode = .worktreeSwitcher
    }
    // ⌘P again closes it.
    await store.send(.togglePresentInMode(.worktreeSwitcher))
    await store.receive(\.setPresented) {
      $0.isPresented = false
      $0.mode = .commands
    }
    await store.receive(\.delegate.dismissedWithoutSelection)
  }

  @Test func togglePresentInMode_whenClosedOpensInThatMode() async {
    let store = TestStore(initialState: CommandPaletteFeature.State()) {
      CommandPaletteFeature()
    }

    await store.send(.togglePresentInMode(.worktreeSwitcher)) {
      $0.isPresented = true
      $0.mode = .worktreeSwitcher
    }
  }

  @Test func togglePresentInMode_whenClosedInTheSameModeStillOpens() async {
    // Every dismiss resets the mode to `.commands`, so a closed palette usually already
    // sits in the mode being asked for. Closed must always open, never toggle off.
    let store = TestStore(initialState: CommandPaletteFeature.State(mode: .commands)) {
      CommandPaletteFeature()
    }

    await store.send(.togglePresentInMode(.commands)) {
      $0.isPresented = true
    }
  }

  @Test func setPresented_falseFromPresentedEmitsDismissedDelegate() async {
    let store = TestStore(
      initialState: CommandPaletteFeature.State(isPresented: true, mode: .worktreeSwitcher)
    ) {
      CommandPaletteFeature()
    }

    await store.send(.setPresented(false)) {
      $0.isPresented = false
      $0.mode = .commands
    }
    await store.receive(\.delegate.dismissedWithoutSelection)
  }

  @Test func setPresented_falseFromNotPresentedDoesNotEmitDelegate() async {
    let store = TestStore(initialState: CommandPaletteFeature.State()) {
      CommandPaletteFeature()
    }
    await store.send(.setPresented(false))
  }

  @Test func activateItem_doesNotEmitDismissedDelegate() async {
    let store = TestStore(initialState: CommandPaletteFeature.State(isPresented: true)) {
      CommandPaletteFeature()
    } withDependencies: {
      $0.date.now = Date(timeIntervalSince1970: 0)
    }

    let item = CommandPaletteItem(
      id: "global.open-settings",
      title: "Open Settings",
      subtitle: nil,
      kind: .openSettings
    )
    await store.send(.activateItem(item)) {
      $0.isPresented = false
      $0.recencyByItemID[item.id] = 0
    }
    // The activation delegate carries the focus — no dismissal echo.
    await store.receive(\.delegate.openSettings)
  }
}

private func makeWorktree(
  id: String,
  name: String,
  detail: String = "detail",
  repoRoot: String,
  workingDirectory: String? = nil
) -> Worktree {
  Worktree(
    id: WorktreeID(id),
    name: name,
    detail: detail,
    workingDirectory: URL(fileURLWithPath: workingDirectory ?? id),
    repositoryRootURL: URL(fileURLWithPath: repoRoot)
  )
}

private func makeRepository(
  rootPath: String,
  name: String,
  worktrees: [Worktree]
) -> Repository {
  let rootURL = URL(fileURLWithPath: rootPath)
  return Repository(
    id: RepositoryID(rootURL.path(percentEncoded: false)),
    rootURL: rootURL,
    name: name,
    worktrees: IdentifiedArray(uniqueElements: worktrees)
  )
}

private func makePullRequest(
  state: PullRequestState = .open,
  isDraft: Bool = false,
  reviewDecision: String? = nil,
  mergeable: String? = nil,
  mergeStateStatus: String? = nil,
  checks: [ForgePullRequestStatusCheck] = []
) -> ForgePullRequest {
  ForgePullRequest(
    number: 1,
    title: "PR",
    state: state,
    additions: 0,
    deletions: 0,
    isDraft: isDraft,
    reviewDecision: reviewDecision,
    mergeable: mergeable,
    mergeStateStatus: mergeStateStatus,
    updatedAt: nil,
    mergedAt: nil,
    url: "https://example.com/pull/1",
    headRefName: "feature",
    baseRefName: "main",
    commitsCount: 1,
    authorLogin: "khoi",
    statusCheckRollup: checks.isEmpty ? nil : ForgePullRequestStatusCheckRollup(checks: checks),
    mergeQueueEntry: nil
  )
}
