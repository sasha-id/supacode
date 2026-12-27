import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import OrderedCollections
import Sharing
import SwiftUI
import Testing

@testable import SupacodeSettingsShared
@testable import supacode

/// Integration coverage for `RepositoriesFeature.State.computeSidebarStructure(...)`.
/// `SidebarHighlightOrdering` and the groups by status (`SidebarStatusGroupsTests`)
/// have their own suites; this file locks the contract on how they fuse: section
/// ordering, dedupe, hotkey numbering, placeholder mode, failed-repo positioning,
/// and the across-bucket dedupe inside `SidebarItemGroup.computeSlots`.
@MainActor
struct SidebarStructureTests {
  // MARK: - Helpers.

  private func makeWorktree(id: String, name: String, repoRoot: URL) -> Worktree {
    Worktree(
      id: WorktreeID(id),
      name: name,
      detail: "",
      workingDirectory: URL(fileURLWithPath: id),
      repositoryRootURL: repoRoot
    )
  }

  private func makeMainWorktree(repoRoot: URL) -> Worktree {
    Worktree(
      id: WorktreeID(repoRoot.path(percentEncoded: false)),
      name: "main",
      detail: "",
      workingDirectory: repoRoot,
      repositoryRootURL: repoRoot
    )
  }

  private func makeState(repositories: [Repository]) -> RepositoriesFeature.State {
    var state = RepositoriesFeature.State(reconciledRepositories: repositories)
    state.isInitialLoadComplete = true
    state.showAtTop([.needsYou, .failed, .pinned, .working])
    return state
  }

  // MARK: - Placeholder mode.

  @Test func placeholderModeEmitsPlaceholderSectionAndEmptyHotkeys() {
    var state = RepositoriesFeature.State()
    state.isInitialLoadComplete = false
    state.repositories = []

    let structure = state.computeSidebarStructure()

    #expect(structure.sections == [.placeholder])
    #expect(structure.hoistedRowIDs.isEmpty)
    #expect(structure.hotkeySlots.isEmpty)
    #expect(structure.numberedRowIDs.isEmpty)
    #expect(structure.repositoryHighlightByID.isEmpty)
    #expect(structure.reorderableRepositoryIDs.isEmpty)
  }

  // MARK: - Quiet worktrees.

  @Test func quietWorktreesProduceNoHighlights() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let feature = makeWorktree(id: "/tmp/repo/wt", name: "feature", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main, feature])
    )
    let state = makeState(repositories: [repository])

    let structure = state.computeSidebarStructure()

    let highlightKinds = structure.sections.compactMap { section -> SidebarStructure.HighlightKind? in
      if case .highlight(let kind, _) = section { return kind }
      return nil
    }
    #expect(highlightKinds.isEmpty)
    #expect(structure.hoistedRowIDs.isEmpty)
  }

  // MARK: - Pinned hoisting.

  @Test func aPinnedMainWorktreeStandsUnderPinnedOnly() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main])
    )
    var state = makeState(repositories: [repository])
    state.$sidebar.withLock { sidebar in
      var section = sidebar.sections[repository.id] ?? .init()
      var pinnedBucket = section.buckets[.pinned] ?? .init()
      pinnedBucket.items[main.id] = .init()
      section.buckets[.pinned] = pinnedBucket
      sidebar.sections[repository.id] = section
    }

    let structure = state.computeSidebarStructure()

    let pinnedIDs = structure.sections.compactMap { section -> [Worktree.ID]? in
      if case .highlight(.pinned, let ids) = section { return ids }
      return nil
    }.flatMap { $0 }
    #expect(pinnedIDs == [main.id])
    #expect(structure.numberedRowIDs == [main.id])
    #expect(structure.hotkeySlots.map(\.id) == [main.id])
  }

  @Test func pinnedPendingWorktreeIsWorkingUntilItIsReady() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main])
    )
    var state = makeState(repositories: [repository])
    let pendingID = WorktreeID("pending:pin")
    state.pendingWorktrees = [
      PendingWorktree(
        id: pendingID,
        repositoryID: repository.id,
        progress: WorktreeCreationProgress(stage: .creatingWorktree, worktreeName: "swift-otter"),
        pinned: true
      )
    ]
    state.reconcileSidebarForTesting()

    let grouped = state.computeSidebarStructure()
    #expect(grouped.sections.first == .highlight(kind: .working, rowIDs: [pendingID]))
  }

  // MARK: - Hotkey order dedupes hoisted rows.

  @Test func hotkeyOrderDoesNotIncludeHoistedRowsTwice() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let pinned = makeWorktree(id: "/tmp/repo/pinned", name: "pinned", repoRoot: repoRoot)
    let extra = makeWorktree(id: "/tmp/repo/extra", name: "extra", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main, pinned, extra])
    )
    var state = makeState(repositories: [repository])
    // Pin `pinned` so it qualifies for the Pinned highlight section.
    state.$sidebar.withLock { sidebar in
      var section = sidebar.sections[repository.id] ?? .init()
      var pinnedBucket = section.buckets[.pinned] ?? .init()
      pinnedBucket.items[pinned.id] = .init()
      section.buckets[.pinned] = pinnedBucket
      sidebar.sections[repository.id] = section
    }

    let structure = state.computeSidebarStructure()

    let hotkeyIDs = structure.hotkeySlots.map(\.id)
    #expect(hotkeyIDs.filter { $0 == pinned.id }.count == 1)
    // Pinned hoist appears before per-repo main in the visible top-down order.
    #expect(hotkeyIDs.prefix(2) == [pinned.id, main.id])
  }

  // MARK: - Per-bucket dedupe.

  @Test func computeSlotsDedupesAcrossPinnedAndUnpinnedBuckets() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let duplicate = makeWorktree(id: "/tmp/repo/dup", name: "duplicate", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main, duplicate])
    )
    var state = makeState(repositories: [repository])
    // Hand-edit pre-state so `duplicate` lives in BOTH .pinned and .unpinned.
    state.$sidebar.withLock { sidebar in
      var section = sidebar.sections[repository.id] ?? .init()
      var pinnedBucket = section.buckets[.pinned] ?? .init()
      pinnedBucket.items[duplicate.id] = .init()
      section.buckets[.pinned] = pinnedBucket
      var unpinnedBucket = section.buckets[.unpinned] ?? .init()
      unpinnedBucket.items[duplicate.id] = .init()
      section.buckets[.unpinned] = unpinnedBucket
      sidebar.sections[repository.id] = section
    }

    let groups = SidebarItemGroup.computeSlots(
      in: state,
      repositoryID: repository.id,
      pendingIDs: [],
      hoistedRowIDs: [],
      nestWorktreesByBranch: false
    )
    let allRowIDs = groups.flatMap { $0.rowIDs }
    #expect(allRowIDs.filter { $0 == duplicate.id }.count == 1)
  }

  // MARK: - Archived rows re-enter while their delete script runs.

  @Test func computeSlotsSurfacesArchivedRowOnlyWhileDeleteScriptRuns() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let archived = makeWorktree(id: "/tmp/repo/arch", name: "arch", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main, archived])
    )
    var state = makeState(repositories: [repository])
    state.$sidebar.withLock { sidebar in
      var section = sidebar.sections[repository.id] ?? .init()
      section.buckets[.unpinned]?.items.removeValue(forKey: archived.id)
      var archivedBucket = section.buckets[.archived] ?? .init()
      archivedBucket.items[archived.id] = .init(archivedAt: .now)
      section.buckets[.archived] = archivedBucket
      sidebar.sections[repository.id] = section
    }
    state.reconcileSidebarForTesting()

    func unpinnedTail() -> [Worktree.ID] {
      SidebarItemGroup.computeSlots(
        in: state,
        repositoryID: repository.id,
        pendingIDs: [],
        hoistedRowIDs: [],
        nestWorktreesByBranch: false
      ).first { $0.slot == .unpinnedTail }?.rowIDs ?? []
    }

    // Idle archived row stays out of the main sidebar.
    #expect(!unpinnedTail().contains(archived.id))

    // Delete script running: the row re-enters the sidebar so the spinner /
    // terminal are reachable.
    state.sidebarItems[id: archived.id]?.lifecycle = .deletingScript
    #expect(unpinnedTail().contains(archived.id))

    // Completion or failure resets to idle: the row drops back to archived-only.
    state.sidebarItems[id: archived.id]?.lifecycle = .idle
    #expect(!unpinnedTail().contains(archived.id))
  }

  // MARK: - Branch nesting alphabetical sort.

  @Test func nestByBranchSortsPinnedAndUnpinnedTailsAlphabetically() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let charlie = makeWorktree(id: "/tmp/repo/charlie", name: "charlie", repoRoot: repoRoot)
    let alpha = makeWorktree(id: "/tmp/repo/alpha", name: "alpha", repoRoot: repoRoot)
    let bravo = makeWorktree(id: "/tmp/repo/bravo", name: "bravo", repoRoot: repoRoot)
    let unpinX = makeWorktree(id: "/tmp/repo/x", name: "x-branch", repoRoot: repoRoot)
    let unpinB = makeWorktree(id: "/tmp/repo/b", name: "b-branch", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main, charlie, alpha, bravo, unpinB, unpinX])
    )
    var state = makeState(repositories: [repository])
    // Pin charlie, alpha, bravo in bucket order DIFFERENT from alphabetical.
    state.$sidebar.withLock { sidebar in
      var section = sidebar.sections[repository.id] ?? .init()
      var pinnedBucket = section.buckets[.pinned] ?? .init()
      pinnedBucket.items[charlie.id] = .init()
      pinnedBucket.items[alpha.id] = .init()
      pinnedBucket.items[bravo.id] = .init()
      section.buckets[.pinned] = pinnedBucket
      var unpinnedBucket = section.buckets[.unpinned] ?? .init()
      unpinnedBucket.items.removeValue(forKey: charlie.id)
      unpinnedBucket.items.removeValue(forKey: alpha.id)
      unpinnedBucket.items.removeValue(forKey: bravo.id)
      section.buckets[.unpinned] = unpinnedBucket
      sidebar.sections[repository.id] = section
    }
    for id in [alpha.id, bravo.id, charlie.id, unpinX.id, unpinB.id] {
      let name = state.sidebarItems[id: id]?.name ?? id.rawValue
      state.sidebarItems[id: id]?.branchName = name
    }
    state.reconcileSidebarForTesting()

    let groups = SidebarItemGroup.computeSlots(
      in: state,
      repositoryID: repository.id,
      pendingIDs: [],
      hoistedRowIDs: [],
      nestWorktreesByBranch: true
    )

    let pinnedTail = groups.first { $0.slot == .pinnedTail }?.rowIDs ?? []
    let unpinnedTail = groups.first { $0.slot == .unpinnedTail }?.rowIDs ?? []
    #expect(pinnedTail == [alpha.id, bravo.id, charlie.id])
    #expect(unpinnedTail == [unpinB.id, unpinX.id])
  }

  @Test func nestByBranchOffPreservesBucketOrder() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let charlie = makeWorktree(id: "/tmp/repo/charlie", name: "charlie", repoRoot: repoRoot)
    let alpha = makeWorktree(id: "/tmp/repo/alpha", name: "alpha", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main, charlie, alpha])
    )
    var state = makeState(repositories: [repository])
    state.$sidebar.withLock { sidebar in
      var section = sidebar.sections[repository.id] ?? .init()
      var pinnedBucket = section.buckets[.pinned] ?? .init()
      pinnedBucket.items[charlie.id] = .init()
      pinnedBucket.items[alpha.id] = .init()
      section.buckets[.pinned] = pinnedBucket
      var unpinnedBucket = section.buckets[.unpinned] ?? .init()
      unpinnedBucket.items.removeValue(forKey: charlie.id)
      unpinnedBucket.items.removeValue(forKey: alpha.id)
      section.buckets[.unpinned] = unpinnedBucket
      sidebar.sections[repository.id] = section
    }
    state.reconcileSidebarForTesting()

    let groups = SidebarItemGroup.computeSlots(
      in: state,
      repositoryID: repository.id,
      pendingIDs: [],
      hoistedRowIDs: [],
      nestWorktreesByBranch: false
    )
    let pinnedTail = groups.first { $0.slot == .pinnedTail }?.rowIDs ?? []
    #expect(pinnedTail == [charlie.id, alpha.id])
  }

  @Test func hotkeySlotsFollowAlphabeticalOrderWhenNestByBranchOn() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let charlie = makeWorktree(id: "/tmp/repo/charlie", name: "charlie", repoRoot: repoRoot)
    let alpha = makeWorktree(id: "/tmp/repo/alpha", name: "alpha", repoRoot: repoRoot)
    let bravo = makeWorktree(id: "/tmp/repo/bravo", name: "bravo", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main, charlie, alpha, bravo])
    )
    var state = makeState(repositories: [repository])
    for id in [alpha.id, bravo.id, charlie.id] {
      let name = state.sidebarItems[id: id]?.name ?? id.rawValue
      state.sidebarItems[id: id]?.branchName = name
    }
    state.$sidebarNestWorktreesByBranch.withLock { $0 = true }
    state.reconcileSidebarForTesting()

    let structure = state.computeSidebarStructure()

    let expectedOrderAfterMain = [alpha.id, bravo.id, charlie.id]
    #expect(structure.hotkeySlots.map(\.id) == [main.id] + expectedOrderAfterMain)
  }

  // MARK: - Working.

  @Test func workingRowsLandInWorkingAndNotInPerRepoTail() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let busy = makeWorktree(id: "/tmp/repo/busy", name: "busy", repoRoot: repoRoot)
    let idle = makeWorktree(id: "/tmp/repo/idle", name: "idle", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main, busy, idle])
    )
    var state = makeState(repositories: [repository])
    state.sidebarItems[id: busy.id]?.runningScripts.append(.init(id: UUID(), tint: .blue))

    let structure = state.computeSidebarStructure()

    let activeIDs = structure.sections.compactMap { section -> [Worktree.ID]? in
      if case .highlight(.working, let ids) = section { return ids }
      return nil
    }.flatMap { $0 }
    #expect(activeIDs == [busy.id])
    #expect(structure.hoistedRowIDs.contains(busy.id))
    // The hoisted row doesn't double-render in the repository section's tail.
    let perRepoTailIDs = structure.sections.compactMap { section -> [Worktree.ID]? in
      if case .repository(_, let groups) = section {
        return groups.flatMap(\.rowIDs)
      }
      return nil
    }.flatMap { $0 }
    #expect(!perRepoTailIDs.contains(busy.id))
  }

  // MARK: - Archived filter.

  @Test func archivedRowsExcludedFromBothHighlights() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let archived = makeWorktree(id: "/tmp/repo/archived", name: "archived", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main, archived])
    )
    var state = makeState(repositories: [repository])
    state.sidebarItems[id: archived.id]?.hasUnseenNotifications = true
    // Mark the row as archived; structure must skip it from both highlights.
    state.$sidebar.withLock { sidebar in
      var section = sidebar.sections[repository.id] ?? .init()
      var archivedBucket = section.buckets[.archived] ?? .init()
      archivedBucket.items[archived.id] = .init(archivedAt: Date(timeIntervalSince1970: 0))
      section.buckets[.archived] = archivedBucket
      sidebar.sections[repository.id] = section
    }

    let structure = state.computeSidebarStructure()
    #expect(!structure.hoistedRowIDs.contains(archived.id))
  }

  // MARK: - Section sort.

  @Test func sectionSortOrderedIsIdentityForManualAndAlphabeticalByName() {
    let zebra = RepositoryID("/tmp/zebra")
    let alpha = RepositoryID("/tmp/alpha")
    let ids = [zebra, alpha]
    let names: [Repository.ID: String] = [zebra: "zebra", alpha: "alpha"]
    #expect(SidebarSectionSort.manual.ordered(ids, name: { names[$0]! }) == ids)
    #expect(
      SidebarSectionSort.alphabetical.ordered(ids, name: { names[$0]! }) == [alpha, zebra])
    #expect(SidebarSectionSort.manual.allowsReordering)
    #expect(!SidebarSectionSort.alphabetical.allowsReordering)
  }

  @Test func sidebarNameOrdersBeforeIsCaseInsensitiveAndTiesOnID() {
    #expect(
      Repository.sidebarNameOrdersBefore("alpha", id: "z", "Bravo", id: "a")
    )
    #expect(
      !Repository.sidebarNameOrdersBefore("Bravo", id: "a", "alpha", id: "z")
    )
    #expect(
      Repository.sidebarNameOrdersBefore("same", id: "a", "same", id: "b")
    )
    #expect(
      !Repository.sidebarNameOrdersBefore("same", id: "b", "same", id: "a")
    )
  }

  @Test func sortByNameReordersSectionsWithoutRewritingPersistedOrder() {
    let zebra = makeRepository(path: "/tmp/zebra")
    let alpha = makeRepository(path: "/tmp/alpha")
    let mango = makeRepository(path: "/tmp/mango")
    var state = makeState(repositories: [zebra, alpha, mango])
    let persisted = [zebra.id, alpha.id, mango.id]
    state.$sidebar.withLock { sidebar in
      var reordered: OrderedDictionary<Repository.ID, SidebarState.Section> = [:]
      for id in persisted {
        reordered[id] = sidebar.sections[id] ?? .init()
      }
      sidebar.sections = reordered
    }
    #expect(state.orderedRepositoryIDs() == persisted)
    #expect(Array(state.sidebar.sections.keys) == persisted)

    let unsorted = state.computeSidebarStructure(sectionSort: .manual)
    #expect(repositorySectionIDs(in: unsorted) == persisted)
    #expect(unsorted.reorderableRepositoryIDs == persisted)

    let sorted = state.computeSidebarStructure(sectionSort: .alphabetical)
    #expect(repositorySectionIDs(in: sorted) == [alpha.id, mango.id, zebra.id])
    // Drag mapping stays in persisted order; the view drops `.onMove` while sorted.
    #expect(sorted.reorderableRepositoryIDs == persisted)
    #expect(state.orderedRepositoryIDs() == persisted)
    #expect(Array(state.sidebar.sections.keys) == persisted)
  }

  @Test func sortByNameUsesCustomTitleOverFolderName() {
    let zebra = makeRepository(path: "/tmp/zebra")
    let alpha = makeRepository(path: "/tmp/alpha")
    var state = makeState(repositories: [zebra, alpha])
    state.$sidebar.withLock { sidebar in
      sidebar.sections[zebra.id, default: .init()].title = "aardvark"
    }

    let sorted = state.computeSidebarStructure(sectionSort: .alphabetical)
    #expect(repositorySectionIDs(in: sorted) == [zebra.id, alpha.id])
  }

  @Test func sortByNameIgnoresStaleSectionTitleForFolderRow() {
    // A folder that was once a customized git repo keeps its section title, but
    // the folder row renders the worktree-item title. Sorting must follow the
    // visible row, not the stale section title.
    let folder = makeFolderRepository(path: "/tmp/mmm-folder")
    let git = makeRepository(path: "/tmp/bbb")
    var state = makeState(repositories: [folder, git])
    state.$sidebar.withLock { sidebar in
      sidebar.sections[folder.id, default: .init()].title = "aaa-stale"
    }

    let sorted = state.computeSidebarStructure(sectionSort: .alphabetical)
    // "aaa-stale" would sort the folder first; its rendered name "mmm-folder" does not.
    #expect(repositorySectionIDs(in: sorted) == [git.id, folder.id])
  }

  @Test func sortByNameIsCaseInsensitiveAndStableOnTies() {
    let bravo = makeRepository(path: "/tmp/Bravo")
    let alphaLower = makeRepository(path: "/tmp/alpha")
    let alphaUpper = makeRepository(path: "/tmp/Alpha-2")
    var state = makeState(repositories: [bravo, alphaUpper, alphaLower])
    state.$sidebar.withLock { sidebar in
      sidebar.sections[alphaUpper.id, default: .init()].title = "alpha"
      sidebar.sections[alphaLower.id, default: .init()].title = "ALPHA"
    }

    let sorted = state.computeSidebarStructure(sectionSort: .alphabetical)
    // Equal names fall back to repository id so the order cannot flip.
    let ids = repositorySectionIDs(in: sorted)
    #expect(ids.last == bravo.id)
    #expect(Set(ids.prefix(2)) == [alphaLower.id, alphaUpper.id])
    #expect(ids.prefix(2).map(\.rawValue) == ids.prefix(2).map(\.rawValue).sorted())
  }

  @Test func sortByNameIncludesFailedAndFolderSections() {
    let zebra = makeRepository(path: "/tmp/zebra")
    let folder = makeFolderRepository(path: "/tmp/beta-folder")
    var state = makeState(repositories: [zebra, folder])
    let failedRoot = URL(fileURLWithPath: "/tmp/aardvark-broken")
    let failedID = RepositoryID(failedRoot.path(percentEncoded: false))
    state.repositoryRoots.append(failedRoot)
    state.loadFailuresByID[failedID] = "boom"

    let sorted = state.computeSidebarStructure(sectionSort: .alphabetical)
    #expect(repositorySectionIDs(in: sorted) == [failedID, folder.id, zebra.id])
  }

  @Test func sortByNameKeepsHighlightSectionsFirst() {
    let zebra = makeRepository(path: "/tmp/zebra")
    let alpha = makeRepository(path: "/tmp/alpha")
    var state = makeState(repositories: [zebra, alpha])
    let pinned = makeWorktree(id: "/tmp/zebra/pin", name: "pin", repoRoot: zebra.rootURL)
    state.repositories[id: zebra.id] = zebra.withWorktrees(
      IdentifiedArray(uniqueElements: [zebra.worktrees[0], pinned])
    )
    state.reconcileSidebarForTesting()
    state.$sidebar.withLock { sidebar in
      var section = sidebar.sections[zebra.id] ?? .init()
      var pinnedBucket = section.buckets[.pinned] ?? .init()
      pinnedBucket.items[pinned.id] = .init()
      section.buckets[.pinned] = pinnedBucket
      sidebar.sections[zebra.id] = section
    }

    let structure = state.computeSidebarStructure(sectionSort: .alphabetical)
    #expect(
      {
        if case .highlight(.pinned, let ids) = structure.sections.first { return ids == [pinned.id] }
        return false
      }())
    #expect(repositorySectionIDs(in: structure) == [alpha.id, zebra.id])
  }

  @Test func sortByNameInterleavesRemoteAndLocalByDisplayName() {
    let localZebra = makeRepository(path: "/tmp/zebra")
    let remoteConfig = TestRemoteRepo(host: RemoteHost(alias: "devbox"), remotePath: "/home/me/alpha")
    let remote = Repository(
      id: RepositoriesFeature.remoteRepositoryID(for: remoteConfig),
      rootURL: URL(fileURLWithPath: remoteConfig.normalizedRemotePath),
      name: remoteConfig.resolvedDisplayName,
      worktrees: IdentifiedArray(uniqueElements: [RepositoriesFeature.remoteMainWorktree(config: remoteConfig)]),
      isGitRepository: true,
      host: remoteConfig.host
    )
    var state = makeState(repositories: [localZebra, remote])
    state.$sidebar.withLock { sidebar in
      var reordered: OrderedDictionary<Repository.ID, SidebarState.Section> = [:]
      reordered[localZebra.id] = sidebar.sections[localZebra.id] ?? .init()
      reordered[remote.id] = sidebar.sections[remote.id] ?? .init()
      sidebar.sections = reordered
    }

    let unsorted = state.computeSidebarStructure(sectionSort: .manual)
    #expect(repositorySectionIDs(in: unsorted) == [localZebra.id, remote.id])

    let sorted = state.computeSidebarStructure(sectionSort: .alphabetical)
    #expect(repositorySectionIDs(in: sorted) == [remote.id, localZebra.id])
    #expect(state.orderedRepositoryIDs() == [localZebra.id, remote.id])
  }

  @Test func sortByNameFollowsATitleEdit() {
    let zebra = makeRepository(path: "/tmp/zebra")
    let alpha = makeRepository(path: "/tmp/alpha")
    var state = makeState(repositories: [zebra, alpha])

    var sorted = state.computeSidebarStructure(sectionSort: .alphabetical)
    #expect(repositorySectionIDs(in: sorted) == [alpha.id, zebra.id])

    state.$sidebar.withLock { sidebar in
      sidebar.sections[alpha.id, default: .init()].title = "zzz-renamed"
    }
    sorted = state.computeSidebarStructure(sectionSort: .alphabetical)
    #expect(repositorySectionIDs(in: sorted) == [zebra.id, alpha.id])
  }

  @Test func sortByNameAssignsHotkeysInVisualOrder() {
    let zebra = makeRepository(path: "/tmp/zebra")
    let alpha = makeRepository(path: "/tmp/alpha")
    var state = makeState(repositories: [zebra, alpha])
    let zebraMain = zebra.worktrees[0].id
    let alphaMain = alpha.worktrees[0].id

    let unsorted = state.computeSidebarStructure(sectionSort: .manual)
    #expect(unsorted.hotkeySlots.map(\.id) == [zebraMain, alphaMain])

    let sorted = state.computeSidebarStructure(sectionSort: .alphabetical)
    #expect(sorted.hotkeySlots.map(\.id) == [alphaMain, zebraMain])
  }

  @Test func sortToggleSharedKeyRebuildsCachedStructure() {
    // Same path the post-reduce hook takes: the View menu writes `@Shared`,
    // then `recomputeSidebarStructureIfChanged` reads it. Isolate AppStorage
    // so a leftover `.alphabetical` cannot leak into later tests.
    withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      let zebra = makeRepository(path: "/tmp/zebra")
      let alpha = makeRepository(path: "/tmp/alpha")
      var state = makeState(repositories: [zebra, alpha])
      state.$sidebar.withLock { sidebar in
        var reordered: OrderedDictionary<Repository.ID, SidebarState.Section> = [:]
        reordered[zebra.id] = sidebar.sections[zebra.id] ?? .init()
        reordered[alpha.id] = sidebar.sections[alpha.id] ?? .init()
        sidebar.sections = reordered
      }
      state.sidebarStructure = state.computeSidebarStructure(sectionSort: .manual)
      #expect(repositorySectionIDs(in: state.sidebarStructure) == [zebra.id, alpha.id])

      @Shared(.sidebarSectionSort) var sectionSort
      $sectionSort.withLock { $0 = .alphabetical }
      state.recomputeSidebarStructureIfChanged()
      #expect(repositorySectionIDs(in: state.sidebarStructure) == [alpha.id, zebra.id])
      #expect(state.orderedRepositoryIDs() == [zebra.id, alpha.id])

      $sectionSort.withLock { $0 = .manual }
      state.recomputeSidebarStructureIfChanged()
      #expect(repositorySectionIDs(in: state.sidebarStructure) == [zebra.id, alpha.id])
    }
  }

  // MARK: - Failed repository section placement.

  @Test func failedRepositorySectionEmittedAtRepositoryRootPosition() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main])
    )
    var state = makeState(repositories: [repository])
    let failedRoot = URL(fileURLWithPath: "/tmp/broken")
    let failedID = RepositoryID(failedRoot.path(percentEncoded: false))
    state.repositoryRoots.append(failedRoot)
    state.loadFailuresByID[failedID] = "boom"

    let structure = state.computeSidebarStructure()

    let failedIndex = structure.sections.firstIndex {
      if case .failedRepository(let id, _, _, _, _) = $0 { return id == failedID }
      return false
    }
    let repoIndex = structure.sections.firstIndex {
      if case .singleWorktree(let id, _) = $0 { return id == repository.id }
      return false
    }
    #expect(failedIndex != nil)
    #expect(repoIndex != nil)
    #expect(structure.reorderableRepositoryIDs.contains(failedID))
  }

  // MARK: - Environment-blocked git repos.

  @Test func environmentBlockedGitRootRendersWarningRowNotFailedRow() {
    // A git root we couldn't list because git is blocked stays visible as a
    // warning row (not removed, not a "broken" failure row).
    var state = makeState(repositories: [])
    let gitRoot = URL(fileURLWithPath: "/tmp/blocked-repo")
    let gitID = RepositoryID(gitRoot.path(percentEncoded: false))
    state.repositoryRoots.append(gitRoot)
    state.gitEnvironmentError = .xcodeLicenseNotAccepted

    let structure = state.computeSidebarStructure()

    #expect(
      structure.sections.contains {
        if case .environmentBlockedRepository(let id, _, _, _) = $0 { return id == gitID }
        return false
      })
    #expect(
      !structure.sections.contains {
        if case .failedRepository(let id, _, _, _, _) = $0 { return id == gitID }
        return false
      })
    #expect(structure.reorderableRepositoryIDs.contains(gitID))
  }

  @Test func unloadedGitRootShowsNoWarningRowWhenGitHealthy() {
    // Without the gate set, an unloaded root is "still loading", not blocked.
    var state = makeState(repositories: [])
    state.repositoryRoots.append(URL(fileURLWithPath: "/tmp/loading-repo"))

    let structure = state.computeSidebarStructure()

    #expect(
      !structure.sections.contains {
        if case .environmentBlockedRepository = $0 { return true }
        return false
      })
  }

  @Test func genuinelyFailedRepoStaysFailedRowEvenWhileGitBlocked() {
    // A missing directory is detectable without git, so it keeps its actionable
    // failure row rather than being masked as merely blocked.
    var state = makeState(repositories: [])
    let failedRoot = URL(fileURLWithPath: "/tmp/missing-dir")
    let failedID = RepositoryID(failedRoot.path(percentEncoded: false))
    state.repositoryRoots.append(failedRoot)
    state.loadFailuresByID[failedID] = "directory not found"
    state.gitEnvironmentError = .xcodeLicenseNotAccepted

    let structure = state.computeSidebarStructure()

    #expect(
      structure.sections.contains {
        if case .failedRepository(let id, _, _, _, _) = $0 { return id == failedID }
        return false
      })
    #expect(
      !structure.sections.contains {
        if case .environmentBlockedRepository(let id, _, _, _) = $0 { return id == failedID }
        return false
      })
  }

  @Test func environmentBlockedRepositoryIDsListsBlockedRootsOnly() {
    // The set that both the warning rows and the terminal-prune shield read from.
    var state = makeState(repositories: [])
    let gitRoot = URL(fileURLWithPath: "/tmp/blocked-repo")
    let gitID = RepositoryID(gitRoot.path(percentEncoded: false))
    state.repositoryRoots.append(gitRoot)

    // Healthy: no gate, so nothing is blocked.
    #expect(state.environmentBlockedRepositoryIDs.isEmpty)

    state.gitEnvironmentError = .xcodeLicenseNotAccepted
    #expect(state.environmentBlockedRepositoryIDs == [gitID])

    // A failure entry means the repo is broken, not merely blocked.
    state.loadFailuresByID[gitID] = "boom"
    #expect(state.environmentBlockedRepositoryIDs.isEmpty)
  }

  // MARK: - Custom repo title flows through to the highlight tag.

  @Test func highlightTagReadsCustomRepoTitleAndColor() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let busy = makeWorktree(id: "/tmp/repo/busy", name: "busy", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "raw-folder-name",
      worktrees: IdentifiedArray(uniqueElements: [main, busy])
    )
    var state = makeState(repositories: [repository])
    state.sidebarItems[id: busy.id]?.runningScripts.append(.init(id: UUID(), tint: .blue))
    state.$sidebar.withLock { sidebar in
      sidebar.sections[repository.id, default: .init()].title = "  Pretty Name  "
      sidebar.sections[repository.id, default: .init()].color = .purple
    }

    let structure = state.computeSidebarStructure()

    let tag = structure.repositoryHighlightByID[repository.id]
    #expect(tag?.repoName == "Pretty Name")
    #expect(tag?.repoColor == .purple)
  }

  @Test func highlightTagReadsFolderTitleAndColorFromSyntheticItem() {
    let folderURL = URL(fileURLWithPath: "/tmp/folder")
    let folderID = Repository.folderWorktreeID(for: folderURL)
    let folderRepo = Repository(
      id: RepositoryID(folderURL.path(percentEncoded: false)),
      rootURL: folderURL,
      name: "folder",
      worktrees: IdentifiedArray(
        uniqueElements: [
          Worktree(
            id: folderID,
            name: "folder",
            detail: "",
            workingDirectory: folderURL,
            repositoryRootURL: folderURL
          )
        ]
      ),
      isGitRepository: false
    )
    var state = makeState(repositories: [folderRepo])
    // Pinning hoists the folder row, which is what builds a highlight tag.
    state.$sidebar.withLock { sidebar in
      sidebar.setCustomization(title: "Files", color: .teal, worktree: folderID, in: folderRepo.id)
      var section = sidebar.sections[folderRepo.id] ?? .init()
      var pinnedBucket = section.buckets[.pinned] ?? .init()
      pinnedBucket.items[folderID] = section.buckets[.unpinned]?.items[folderID] ?? .init()
      section.buckets[.pinned] = pinnedBucket
      section.buckets[.unpinned]?.items.removeValue(forKey: folderID)
      sidebar.sections[folderRepo.id] = section
    }

    let structure = state.computeSidebarStructure()

    // A folder's customization lives on its row, not the section, so the tag
    // has to read there — the same place the sidebar row renders from.
    let tag = structure.repositoryHighlightByID[folderRepo.id]
    #expect(tag?.repoName == "Files")
    #expect(tag?.repoColor == .teal)
  }

  @Test func highlightTagFallsBackToRepositoryNameOnEmptyCustomTitle() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let busy = makeWorktree(id: "/tmp/repo/busy", name: "busy", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "fallback-name",
      worktrees: IdentifiedArray(uniqueElements: [main, busy])
    )
    var state = makeState(repositories: [repository])
    state.sidebarItems[id: busy.id]?.runningScripts.append(.init(id: UUID(), tint: .blue))
    state.$sidebar.withLock { sidebar in
      sidebar.sections[repository.id, default: .init()].title = "   "
    }

    let structure = state.computeSidebarStructure()

    #expect(structure.repositoryHighlightByID[repository.id]?.repoName == "fallback-name")
  }

  // MARK: - Worktrees being made or removed.

  @Test(arguments: [
    SidebarItemFeature.State.Lifecycle.pending, .archiving, .deletingScript, .deleting,
  ])
  func rowBeingMadeOrRemovedIsWorking(lifecycle: SidebarItemFeature.State.Lifecycle) {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let changing = makeWorktree(id: "/tmp/repo/changing", name: "changing", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main, changing])
    )
    var state = makeState(repositories: [repository])
    state.sidebarItems[id: changing.id]?.lifecycle = lifecycle

    let structure = state.computeSidebarStructure()

    #expect(structure.sections.first == .highlight(kind: .working, rowIDs: [changing.id]))
  }

  // MARK: - Git main detected at any pinned-bucket position.

  @Test func gitMainAtNonZeroPinnedIndexStillRoutesToMainSlot() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let other = makeWorktree(id: "/tmp/repo/other", name: "other", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main, other])
    )
    var state = makeState(repositories: [repository])
    // Corrupted pre-state: main lives at index 1 of `.pinned`, not 0. We
    // bypass `rebuildSidebarGrouping` (which would re-seed main at index 0)
    // by writing directly to `state.sidebarGrouping`.
    var bucket = SidebarGrouping.BucketGrouping()
    bucket[.pinned] = [other.id, main.id]
    bucket[.unpinned] = []
    bucket[.archived] = []
    state.sidebarGrouping = SidebarGrouping(bucketsByRepository: [repository.id: bucket])

    let groups = SidebarItemGroup.computeSlots(
      in: state,
      repositoryID: repository.id,
      pendingIDs: [],
      hoistedRowIDs: [],
      nestWorktreesByBranch: false
    )
    let mainGroup = groups.first { if case .main = $0.slot { return true } else { return false } }
    let pinnedTail = groups.first { if case .pinnedTail = $0.slot { return true } else { return false } }
    #expect(mainGroup?.rowIDs == [main.id])
    #expect(pinnedTail?.rowIDs == [other.id])
  }

  // MARK: - Folder hoist drops the folder section.

  @Test func folderRowHoistedIntoHighlightIsOmittedFromItsFolderSection() {
    let folderURL = URL(fileURLWithPath: "/tmp/folder")
    let folderID = Repository.folderWorktreeID(for: folderURL)
    let folderRepo = Repository(
      id: RepositoryID(folderURL.path(percentEncoded: false)),
      rootURL: folderURL,
      name: "folder",
      worktrees: IdentifiedArray(
        uniqueElements: [
          Worktree(
            id: folderID,
            name: "folder",
            detail: "",
            workingDirectory: folderURL,
            repositoryRootURL: folderURL
          )
        ]
      ),
      isGitRepository: false
    )
    var state = makeState(repositories: [folderRepo])
    state.$sidebar.withLock { sidebar in
      var section = sidebar.sections[folderRepo.id] ?? .init()
      var pinnedBucket = section.buckets[.pinned] ?? .init()
      pinnedBucket.items[folderID] = .init()
      section.buckets[.pinned] = pinnedBucket
      // Remove the default `.unpinned` seed so the row only lives in `.pinned`.
      section.buckets[.unpinned]?.items.removeValue(forKey: folderID)
      sidebar.sections[folderRepo.id] = section
    }

    let structure = state.computeSidebarStructure()

    let hasFolderSection = structure.sections.contains {
      if case .folder(_, let id) = $0 { return id == folderID }
      return false
    }
    let pinnedIDs = structure.sections.compactMap { section -> [Worktree.ID]? in
      if case .highlight(.pinned, let ids) = section { return ids }
      return nil
    }.flatMap { $0 }
    #expect(pinnedIDs == [folderID])
    #expect(!hasFolderSection)
  }

  // MARK: - SidebarItemGroup.translateFilteredMove.

  @Test func translateFilteredMoveMapsAcrossHoistedRows() {
    let full: [Worktree.ID] = ["a", "b", "c", "d", "e"]
    let visible: [Worktree.ID] = ["a", "b", "d", "e"]  // c is hoisted.

    // Move visible offset 2 (d) to visible offset 0 (before a).
    let result = SidebarItemGroup.translateFilteredMove(
      offsets: IndexSet([2]),
      destination: 0,
      visibleIDs: visible,
      fullIDs: full
    )
    #expect(result?.offsets == IndexSet([3]))
    #expect(result?.destination == 0)
  }

  @Test func translateFilteredMoveDestinationPastEndMapsToFullEnd() {
    let full: [Worktree.ID] = ["a", "b", "c", "d"]
    let visible: [Worktree.ID] = ["a", "c", "d"]  // b is hoisted.

    let result = SidebarItemGroup.translateFilteredMove(
      offsets: IndexSet([0]),
      destination: visible.count,
      visibleIDs: visible,
      fullIDs: full
    )
    #expect(result?.offsets == IndexSet([0]))
    #expect(result?.destination == full.count)
  }

  @Test func translateFilteredMoveReturnsNilForOutOfRangeOffset() {
    let full: [Worktree.ID] = ["a", "b", "c"]
    let visible: [Worktree.ID] = ["a", "c"]

    let result = SidebarItemGroup.translateFilteredMove(
      offsets: IndexSet([5]),
      destination: 0,
      visibleIDs: visible,
      fullIDs: full
    )
    #expect(result == nil)
  }

  @Test func translateFilteredMoveReturnsNilForOutOfRangeDestination() {
    let full: [Worktree.ID] = ["a", "b", "c"]
    let visible: [Worktree.ID] = ["a", "c"]

    let result = SidebarItemGroup.translateFilteredMove(
      offsets: IndexSet([0]),
      destination: 99,
      visibleIDs: visible,
      fullIDs: full
    )
    #expect(result == nil)
  }

  @Test func translateFilteredMoveReturnsNilWhenVisibleHasIDNotInFull() {
    let full: [Worktree.ID] = ["a", "b"]
    let visible: [Worktree.ID] = ["a", "ghost"]  // "ghost" isn't in full.

    let result = SidebarItemGroup.translateFilteredMove(
      offsets: IndexSet([1]),
      destination: 0,
      visibleIDs: visible,
      fullIDs: full
    )
    #expect(result == nil)
  }

  @Test func translateFilteredMoveAppliedYieldsExpectedFullOrder() {
    let full: [Worktree.ID] = ["a", "b", "c", "d", "e"]
    let visible: [Worktree.ID] = ["a", "b", "d", "e"]  // c is hoisted.

    // Drag b (visible 1) past d (to before e, visible 3).
    let translated = SidebarItemGroup.translateFilteredMove(
      offsets: IndexSet([1]),
      destination: 3,
      visibleIDs: visible,
      fullIDs: full
    )
    #expect(translated != nil)
    guard let translated else { return }

    var reordered = full
    reordered.move(fromOffsets: translated.offsets, toOffset: translated.destination)
    // Hoisted c stays put relative to its neighbors; b lands before e.
    #expect(reordered == ["a", "c", "d", "b", "e"])
  }

  @Test func translateFilteredMoveHandlesEmptyOffsets() {
    let full: [Worktree.ID] = ["a", "b"]
    let visible: [Worktree.ID] = ["a", "b"]

    let result = SidebarItemGroup.translateFilteredMove(
      offsets: IndexSet(),
      destination: 1,
      visibleIDs: visible,
      fullIDs: full
    )
    #expect(result?.offsets == IndexSet())
    #expect(result?.destination == 1)
  }

  @Test func translateFilteredMoveLastVisibleIndexMapsBeforeHoistedTail() {
    // Inclusive upper-bound test: visible's last index (NOT past-end) when
    // followed by a hoisted tail row must map to its own full index, not the
    // full-end. Drops the dragged row before the hoisted tail, not after.
    let full: [Worktree.ID] = ["a", "b", "c", "d"]  // d is hoisted.
    let visible: [Worktree.ID] = ["a", "b", "c"]

    let translated = SidebarItemGroup.translateFilteredMove(
      offsets: IndexSet([0]),
      destination: visible.count - 1,
      visibleIDs: visible,
      fullIDs: full
    )
    #expect(translated != nil)
    guard let translated else { return }
    #expect(translated.offsets == IndexSet([0]))
    #expect(translated.destination == 2)

    var reordered = full
    reordered.move(fromOffsets: translated.offsets, toOffset: translated.destination)
    // Hoisted d stays last; a moves to just before c.
    #expect(reordered == ["b", "a", "c", "d"])
  }

  // MARK: - What rows and headings show.

  /// `main` and one worktree per name in one repository, each with its status.
  private func makeState(
    _ statuses: KeyValuePairs<String, ActivityStatus>, collapsed prefixes: Set<String> = []
  ) -> RepositoriesFeature.State {
    let root = URL(fileURLWithPath: "/tmp/repo")
    let worktrees = statuses.map { makeWorktree(id: "/tmp/repo/\($0.key)", name: $0.key, repoRoot: root) }
    let repository = Repository(
      id: RepositoryID("/tmp/repo"), rootURL: root, name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [makeMainWorktree(repoRoot: root)] + worktrees))
    var state = makeState(repositories: [repository])
    for (name, status) in statuses {
      state.sidebarItems[id: WorktreeID("/tmp/repo/\(name)")]?.agentSnapshot.statuses = [
        AgentStatus(
          agent: .claude, surfaceID: UUID(),
          state: ActivityState(status, since: Date(timeIntervalSince1970: 1)))
      ]
    }
    state.$sidebar.withLock { sidebar in
      sidebar.sections[repository.id, default: .init()].buckets[.unpinned, default: .init()]
        .collapsedBranchPrefixes = prefixes
    }
    state.$sidebarNestWorktreesByBranch.withLock { $0 = true }
    state.reconcileSidebarForTesting()
    return state
  }

  private func nestedRows(_ state: RepositoriesFeature.State) -> [SidebarBranchNesting.Row] {
    state.sidebarStructure.sections.flatMap { section in
      if case .repository(_, let groups) = section { groups.flatMap(\.rows) } else { [SidebarBranchNesting.Row]() }
    }
  }

  private static let bugfixes: KeyValuePairs<String, ActivityStatus> = [
    "bugfix/a": .failed, "bugfix/b": .waiting, "bugfix/c": .working, "bugfix/d": .working,
  ]

  @Test func closedGroupCounts() {
    let state = makeState(Self.bugfixes, collapsed: ["bugfix"])

    // All four stand at the top. The group stays, so nothing in it can hide.
    guard case .groupHeader("bugfix", _, 0, true, let members)? = nestedRows(state).last else {
      Issue.record("Expected the closed group, got \(nestedRows(state))")
      return
    }
    #expect(members.count == 4)
    let counts = state.statusCountsByRepositoryID["/tmp/repo"]?.byBranchPrefix["bugfix"]
    #expect(counts == StatusCounts([.failed, .waiting, .working, .working]))
  }

  @Test func aNameGroupKeepsItsNamesWhenOneOfTwoLeaves() {
    let quiet = makeState(["docs/a": .idle, "docs/b": .idle])
    let busy = makeState(["docs/a": .idle, "docs/b": .working])

    let row = SidebarBranchNesting.Row.leaf(id: "/tmp/repo/docs/a", depth: 1, displayName: "a")
    #expect(nestedRows(quiet).contains(row))
    #expect(nestedRows(busy).contains(row))
    #expect(!nestedRows(busy).contains { $0.id == "leaf:/tmp/repo/docs/b" })
  }

  @Test func similarNamesKeepWhatTellsThemApart() {
    let window = "bugfix/stop-map-tiles-reloading-when-the-window-resizes"
    let language = "bugfix/stop-map-tiles-reloading-when-the-language-changes"
    let state = makeState([window: .idle, language: .waiting])

    let tails = state.sidebarStructure.nameTailByID
    #expect(tails[WorktreeID("/tmp/repo/\(window)")] == "window-resizes".count)
    #expect(tails[WorktreeID("/tmp/repo/\(language)")] == "language-changes".count)
  }

  @Test func headingsFollowTheRepository() {
    var state = makeState(["a": .idle])
    state.$sidebar.withLock { sidebar in
      sidebar.sections["/tmp/repo", default: .init()].title = "Shop"
      sidebar.sections["/tmp/repo", default: .init()].color = .green
      sidebar.sections["/tmp/repo", default: .init()].collapsed = true
    }
    state.recomputeSidebarStructureIfChanged()

    #expect(
      state.sidebarStructure.headingByID == [
        "/tmp/repo": SidebarRepositoryHeading(name: "Shop", color: .green, hostInfo: nil, isExpanded: false)
      ])
  }

  @Test func onlyRowsThatNeedThePersonAreMarked() {
    var state = makeState(["a": .waiting, "b": .failed, "c": .working, "d": .idle])
    // Above the list: Needs you 25 + 22, Failed 25 + 22, Working 25 + 22.
    #expect(
      state.sidebarStructure.topScrollMarks == [
        KitScrollMark(position: (25 + 11) / 141, status: .waiting),
        KitScrollMark(position: (25 + 22 + 25 + 11) / 141, status: .failed),
      ])
    #expect(state.sidebarStructure.scrollMarks.isEmpty)

    state.showAtTop([.pinned, .working])
    state.sidebarItems[id: "/tmp/repo/c"]?.agentSnapshot.statuses = []
    state.recomputeSidebarStructureIfChanged()
    // The heading, then main, a, b, c, d.
    #expect(state.sidebarStructure.topScrollMarks.isEmpty)
    #expect(state.sidebarStructure.scrollMarks.map(\.status) == [.waiting, .failed])
    let waitingRow: CGFloat = 25 + 22 + 11
    let listHeight: CGFloat = 25 + 5 * 22
    #expect(state.sidebarStructure.scrollMarks.first?.position == waitingRow / listHeight)

    // The heading of a filter stands above the list.
    state.statusFilter = .failed
    state.recomputeSidebarStructureIfChanged()
    #expect(state.sidebarStructure.topScrollMarks.isEmpty)
    #expect(state.sidebarStructure.scrollMarks == [KitScrollMark(position: 0.5, status: .failed)])
  }

  @Test func theGroupsStandAboveTheListAndLittleGapsInIt() {
    let quiet = makeState(repositories: [
      makeRepository(path: "/tmp/one"), makeRepository(path: "/tmp/two"),
      Repository(
        id: "/tmp/three", rootURL: URL(fileURLWithPath: "/tmp/three"), name: "three",
        worktrees: IdentifiedArray(
          uniqueElements: ["x", "y"].map {
            makeWorktree(id: "/tmp/three/\($0)", name: $0, repoRoot: URL(fileURLWithPath: "/tmp/three"))
          })),
    ])
    #expect(quiet.computeSidebarStructure().raisedSectionIDs == [.repository("/tmp/three")])
    #expect(quiet.computeSidebarStructure().topSections.isEmpty)

    let busy = makeState(["a": .waiting, "b": .working]).sidebarStructure
    #expect(busy.topSections.map(\.id) == [.highlight(.needsYou), .highlight(.working)])
    #expect(busy.listSections.map(\.id) == [.repository("/tmp/repo")])
    #expect(busy.raisedSectionIDs.isEmpty)

    var filtered = makeState(["a": .waiting])
    filtered.statusFilter = .waiting
    #expect(filtered.computeSidebarStructure().topSections.isEmpty)
    #expect(filtered.computeSidebarStructure().listSections.map(\.id) == [.highlight(.needsYou)])
  }

  @Test func aStatusChangeKeepsTheNamesAndARenameDoesNot() {
    var state = makeState(["a": .idle, "b": .idle])
    let headings = state.sidebarStructure.headingByID
    let tails = state.sidebarStructure.nameTailByID
    // Poisoned, so that computing them again shows.
    state.sidebarStructure.headingByID = [:]
    state.sidebarStructure.nameTailByID = ["/tmp/repo/a": 99]

    state.sidebarItems[id: "/tmp/repo/a"]?.agentSnapshot.statuses = []
    state.sidebarItems[id: "/tmp/repo/b"]?.isProgressBusy = true
    state.recomputeSidebarStructureIfChanged()
    #expect(state.sidebarStructure.hoistedRowIDs == ["/tmp/repo/b"])
    #expect(state.sidebarStructure.nameTailByID == ["/tmp/repo/a": 99])
    #expect(state.sidebarStructure.headingByID.isEmpty)

    state.sidebarItems[id: "/tmp/repo/a"]?.branchName = "renamed"
    state.recomputeSidebarStructureIfChanged()
    #expect(state.sidebarStructure.nameTailByID["/tmp/repo/a"] == "renamed".count)
    #expect(state.sidebarStructure.nameTailByID["/tmp/repo/b"] == tails["/tmp/repo/b"])
    #expect(state.sidebarStructure.headingByID == headings)
  }

  @Test func closedPinnedRowsAreSkippedByKeysAndMarks() {
    withDependencies {
      $0.defaultInMemoryStorage = InMemoryStorage()
    } operation: {
      let pinned = WorktreeID("/tmp/repo/pinned")
      var state = makeState(["pinned": .waiting, "quiet": .idle])
      state.showAtTop([.pinned, .working])
      state.$sidebar.withLock { $0.insert(worktree: pinned, in: "/tmp/repo", bucket: .pinned) }
      state.$sidebar.withLock {
        $0.sections["/tmp/repo"]?.buckets[.unpinned]?.items.removeValue(forKey: pinned)
      }
      state.reconcileSidebarForTesting()
      #expect(state.sidebarStructure.hotkeySlots.first?.id == pinned)
      // The groups scroll by themselves, so the mark is not beside the list.
      #expect(state.sidebarStructure.topScrollMarks == [KitScrollMark(position: (25 + 11) / 47, status: .waiting)])
      #expect(state.sidebarStructure.scrollMarks.isEmpty)

      @Shared(.sidebarPinnedClosed) var isPinnedClosed
      $isPinnedClosed.withLock { $0 = true }
      state.recomputeSidebarStructureIfChanged()

      #expect(state.sidebarStructure.sections.first == .highlight(kind: .pinned, rowIDs: [pinned]))
      #expect(!state.sidebarStructure.hotkeySlots.map(\.id).contains(pinned))
      // Its number still leads there.
      #expect(state.sidebarStructure.numberedRowIDs == [pinned])
      #expect(state.sidebarStructure.topScrollMarks.isEmpty)
      #expect(state.sidebarStructure.openTopRowIDs.isEmpty)
      // Nor is it a target beside others.
      state.sidebarSelectedWorktreeIDs = [pinned, "/tmp/repo/quiet"]
      state.applyCacheRecomputes(.sidebarSelectionSlice)
      #expect(state.sidebarSelectionSlice.rows.map(\.id) == ["/tmp/repo/quiet"])
      state.selection = .worktree("/tmp/repo/quiet")
      #expect(state.worktreeID(byOffset: 1) == "/tmp/repo")
      #expect(state.worktreeID(byOffset: -1) == "/tmp/repo")
    }
  }

  @Test func numbersFollowThePinnedRowsFromTopToBottom() async {
    var state = makeState([
      "j": .idle, "i": .waiting, "h": .idle, "g": .idle, "f": .failed, "e": .idle, "d": .idle, "c": .idle,
      "b": .working, "a": .idle, "loose": .idle,
    ])
    let pins = ["j", "i", "h", "g", "f", "e", "d", "c", "b", "a"].map { WorktreeID("/tmp/repo/\($0)") }
    state.$sidebar.withLock { sidebar in
      for id in pins.reversed() { sidebar.pin(worktree: id, in: "/tmp/repo") }
    }
    state.reconcileSidebarForTesting()

    // Pinned by name, then the pinned ones that stand further down: i waits, f failed, b works and is the tenth.
    let numbered = ["a", "c", "d", "e", "g", "h", "j", "i", "f"].map { WorktreeID("/tmp/repo/\($0)") }
    #expect(state.sidebarStructure.numberedRowIDs == numbered)
    #expect(state.sidebarStructure.topRowIDs == numbered + [pins[8]])
    #expect(state.sidebarStructure.isPinned(pins[9]))
    #expect(!state.sidebarStructure.isPinned(pins[1]))
    // Next and previous walk the same order.
    #expect(state.sidebarStructure.hotkeySlots.map(\.id).filter(numbered.contains) == numbered)

    let store = TestStore(initialState: state) { RepositoriesFeature() }
    store.exhaustivity = .off
    await store.send(.selectWorktreeAtHotkeySlot(1))
    await store.receive(\.selectWorktree)
    #expect(store.state.selectedWorktreeID == numbered[1])
    await store.send(.selectNextWorktree)
    await store.receive(\.selectWorktree)
    #expect(store.state.selectedWorktreeID == numbered[2])
    await store.send(.setStatusFilter(.failed))
    #expect(store.state.sidebarStructure.topRowIDs.isEmpty)
    #expect(store.state.sidebarStructure.numberedRowIDs == numbered)
  }

  @Test func aPinWithoutARowHasNoNumber() {
    var state = makeState(["a": .idle])
    state.$sidebar.withLock { sidebar in
      sidebar.pin(worktree: "/tmp/repo/a", in: "/tmp/repo")
      sidebar.pin(worktree: "/tmp/repo/gone", in: "/tmp/repo")
    }
    state.reconcileSidebarForTesting()
    #expect(state.sidebarStructure.numberedRowIDs == ["/tmp/repo/a"])
  }

  @Test func aNewStatusLeavesTheRenamedRowInItsPlace() async {
    let row = WorktreeID("/tmp/repo/a")
    let store = TestStore(initialState: makeState(["a": .waiting, "b": .idle])) { RepositoriesFeature() }
    store.exhaustivity = .off
    let needsYou = SidebarStructure.Section.highlight(kind: .needsYou, rowIDs: [row])

    await store.send(.beginRename(.worktree(row, "/tmp/repo")))
    await store.send(.sidebarItems(.element(id: row, action: .agentSnapshotChanged(.init()))))
    #expect(store.state.sidebarItems[id: row]?.activity.status == .idle)
    #expect(store.state.sidebarStructure.sections.first == needsYou)

    await store.send(.cancelRename)
    #expect(!store.state.sidebarStructure.hoistedRowIDs.contains(row))
  }

  @Test func colourForThree() async {
    let state = makeState(["a": .idle, "b": .idle, "c": .idle, "d": .idle])
    let targets = ["a", "b", "c"].map {
      RepositoriesFeature.DeleteWorktreeTarget(worktreeID: WorktreeID("/tmp/repo/\($0)"), repositoryID: "/tmp/repo")
    }
    let gone = RepositoriesFeature.DeleteWorktreeTarget(worktreeID: "/tmp/repo/gone", repositoryID: "/tmp/repo")
    let store = TestStore(initialState: state) { RepositoriesFeature() }
    store.exhaustivity = .off

    await store.send(.commitRename("Mine", for: .worktree("/tmp/repo/a", "/tmp/repo")))
    await store.send(.setColor(.green, worktrees: targets + [gone], repositoryID: nil))
    #expect(targets.allSatisfy { store.state.sidebarItems[id: $0.worktreeID]?.customTint == .green })
    #expect(store.state.sidebarItems[id: "/tmp/repo/d"]?.customTint == nil)
    #expect(store.state.sidebarItems[id: "/tmp/repo/a"]?.customTitle == "Mine")
    #expect(store.state.sidebar.currentBucket(of: gone.worktreeID, in: "/tmp/repo") == nil)

    await store.send(.setColor(nil, worktrees: targets, repositoryID: nil))
    #expect(targets.allSatisfy { store.state.sidebarItems[id: $0.worktreeID]?.customTint == nil })
  }

  @Test func threeMissingShowsDeleteAll() {
    var state = makeState(["a": .idle, "b": .idle, "c": .idle, "d": .idle])
    let missing = ["a", "b", "c"].map { WorktreeID("/tmp/repo/\($0)") }
    state.sidebarItems[id: missing[0]]?.isMissing = true
    state.recomputeSidebarStructureIfChanged()
    #expect(state.sidebarStructure.missingRowIDs.isEmpty)

    for id in missing { state.sidebarItems[id: id]?.isMissing = true }
    state.recomputeSidebarStructureIfChanged()
    #expect(Set(state.sidebarStructure.missingRowIDs["/tmp/repo"] ?? []) == Set(missing))
    #expect(state.sidebarItems[id: missing[0]]?.step == "Folder missing")
  }

  @Test func onlyTheRenamedRowGetsTheField() {
    let renaming = SidebarRenaming(
      target: .worktree("a", "/tmp/repo"), rowID: "a", name: "", placeholder: "a")
    let context = SidebarListContext(
      nameTailByID: [:], shortcutHintByID: [:], selectedRowIDs: [], isFocused: true, renaming: renaming)
    #expect(context.restricted(to: ["a", "b"]).row("a").renaming == renaming)
    #expect(context.row("b") == SidebarRowContext())
    #expect(context.restricted(to: ["b"]).renaming == nil)
  }

  @Test func aFilterTakesHiddenRowsOutOfTheTargets() async {
    let finished = WorktreeID("/tmp/repo/finished")
    let quiet = WorktreeID("/tmp/repo/quiet")
    var state = makeState(["finished": .finished, "quiet": .idle])
    state.selection = .worktree(quiet)
    state.sidebarSelectedWorktreeIDs = [finished, quiet]
    state.applyPostReduceCacheRecomputes()
    let store = TestStore(initialState: state) { RepositoriesFeature() }
    store.exhaustivity = .off
    #expect(store.state.sidebarSelectionSlice.deleteTargets.count == 2)

    await store.send(.setStatusFilter(.finished))
    #expect(store.state.sidebarSelectionSlice.rows.map(\.id) == [finished])
    #expect(store.state.sidebarSelectionSlice.archiveTargets.map(\.worktreeID) == [finished])
    #expect(store.state.sidebarSelectionSlice.deleteTargets.map(\.worktreeID) == [finished])
    #expect(store.state.selectedWorktreeID == quiet)
    #expect(store.state.isHiddenByFilter(quiet))
    #expect(!store.state.isHiddenByFilter(finished))

    // Its status changes, so it leaves the list and the targets.
    await store.send(.sidebarItems(.element(id: finished, action: .agentSnapshotChanged(.init()))))
    #expect(store.state.sidebarSelectionSlice.rows.isEmpty)
    #expect(store.state.sidebarSelectionSlice.archiveTargets.isEmpty)
    #expect(store.state.sidebarSelectionSlice.deleteTargets.isEmpty)

    await store.send(.setStatusFilter(.all))
    #expect(store.state.sidebarSelectionSlice.deleteTargets.count == 2)
    #expect(!store.state.isHiddenByFilter(quiet))
  }

  @Test func groupingKeepsAnArchivedRowWhoseDeleteScriptRuns() {
    var state = makeState(["docs/a": .idle, "docs/b": .idle])
    let archived = WorktreeID("/tmp/repo/docs/b")
    state.$sidebar.withLock { sidebar in
      sidebar.sections["/tmp/repo"]?.buckets[.unpinned]?.items.removeValue(forKey: archived)
      sidebar.insert(
        worktree: archived, in: "/tmp/repo", bucket: .archived,
        item: .init(archivedAt: Date(timeIntervalSince1970: 0)))
    }
    state.reconcileSidebarForTesting()
    state.sidebarItems[id: archived]?.lifecycle = .deletingScript

    let groups = SidebarItemGroup.computeSlots(
      in: state, repositoryID: "/tmp/repo", pendingIDs: [], hoistedRowIDs: [], nestWorktreesByBranch: true)
    #expect(
      groups.flatMap(\.rows).contains(.leaf(id: archived, depth: 1, displayName: "b")))
  }

  @Test func aSelectionReachesOnlyItsOwnSection() {
    let context = SidebarListContext(
      nameTailByID: ["a": 3], shortcutHintByID: [:], selectedRowIDs: ["a"], isFocused: true)
    #expect(
      context.restricted(to: ["a", "b"]).row("a")
        == SidebarRowContext(nameTail: 3, isSelected: true, isFocused: true))
    #expect(context.row("b") == SidebarRowContext())

    let other = context.restricted(to: ["b"])
    #expect(other.selectedRowIDs.isEmpty)
    #expect(!other.isFocused)
  }

  // MARK: - Selection slice cache.

  /// Poisons the cache so a recompute is observable: if the action's
  /// invalidations don't include `.sidebarSelectionSlice`, the sentinel survives.
  private static let poisonedSelectionSlice = SidebarSelectionSlice(
    rows: [],
    archiveTargets: [],
    deleteTargets: [.init(worktreeID: "/poison", repositoryID: "/poison")]
  )

  private func repositorySectionIDs(in structure: SidebarStructure) -> [Repository.ID] {
    structure.sections.compactMap { section in
      switch section {
      case .repository(let id, _), .folder(let id, _), .singleWorktree(let id, _),
        .failedRepository(let id, _, _, _, _),
        .environmentBlockedRepository(let id, _, _, _):
        return id
      case .highlight, .placeholder:
        return nil
      }
    }
  }

  private func makeRepository(path: String) -> Repository {
    let repoRoot = URL(fileURLWithPath: path)
    return Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: repoRoot.lastPathComponent,
      worktrees: IdentifiedArray(uniqueElements: [makeMainWorktree(repoRoot: repoRoot)])
    )
  }

  private func makeFolderRepository(path: String) -> Repository {
    let folderURL = URL(fileURLWithPath: path)
    return Repository(
      id: RepositoryID(folderURL.path(percentEncoded: false)),
      rootURL: folderURL,
      name: folderURL.lastPathComponent,
      worktrees: IdentifiedArray(
        uniqueElements: [
          Worktree(
            id: Repository.folderWorktreeID(for: folderURL),
            name: folderURL.lastPathComponent,
            detail: "",
            workingDirectory: folderURL,
            repositoryRootURL: folderURL
          )
        ]
      ),
      isGitRepository: false
    )
  }

  @Test func selectionChangeRecomputesSelectionSlice() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let feature = makeWorktree(id: "/tmp/repo/wt", name: "feature", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main, feature])
    )
    var state = makeState(repositories: [repository])
    state.sidebarSelectionSlice = Self.poisonedSelectionSlice

    state.sidebarSelectedWorktreeIDs = [feature.id]
    let action = RepositoriesFeature.Action.setSidebarSelectedWorktreeIDs([feature.id])
    #expect(action.cacheInvalidations.contains(.sidebarSelectionSlice))
    state.applyCacheRecomputes(action.cacheInvalidations)

    #expect(state.sidebarSelectionSlice.rows.map(\.id) == [feature.id])
    #expect(state.sidebarSelectionSlice.deleteTargets.map(\.worktreeID) == [feature.id])
  }

  @Test func perLeafTicksLeaveSelectionSliceUntouched() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let feature = makeWorktree(id: "/tmp/repo/wt", name: "feature", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main, feature])
    )
    var state = makeState(repositories: [repository])
    state.sidebarSelectedWorktreeIDs = [feature.id]

    // An agent tick, a notification append, and a running-script update are the
    // per-leaf storms the sidebar rule forbids fanning out to every row.
    let ticks: [RepositoriesFeature.Action] = [
      .sidebarItems(.element(id: feature.id, action: .agentSnapshotChanged(.init(isWorking: true)))),
      .sidebarItems(
        .element(
          id: feature.id,
          action: .terminalProjectionChanged(
            WorktreeRowProjection(
              surfaceIDs: [],
              isProgressBusy: true,
              hasUnseenNotifications: true,
              notifications: [],
              runningScripts: [.init(id: UUID(), tint: .blue)]
            )
          )
        )
      ),
    ]

    for tick in ticks {
      state.sidebarSelectionSlice = Self.poisonedSelectionSlice
      #expect(!tick.cacheInvalidations.contains(.sidebarSelectionSlice))
      state.applyCacheRecomputes(tick.cacheInvalidations)
      #expect(state.sidebarSelectionSlice == Self.poisonedSelectionSlice)
    }
  }

  @Test func contextMenuOpenWorktreeLeavesSelectionSliceUntouched() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main])
    )
    var state = makeState(repositories: [repository])
    state.sidebarSelectionSlice = Self.poisonedSelectionSlice

    let action = RepositoriesFeature.Action.contextMenuOpenWorktree(main.id, .finder)
    #expect(action.cacheInvalidations.isEmpty)
    state.applyCacheRecomputes(action.cacheInvalidations)

    #expect(state.sidebarSelectionSlice == Self.poisonedSelectionSlice)
  }

  @Test func pinFlipRecomputesSelectionSliceSoTheContextMenuLabelStaysFresh() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let feature = makeWorktree(id: "/tmp/repo/wt", name: "feature", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main, feature])
    )
    var state = makeState(repositories: [repository])
    state.sidebarSelectedWorktreeIDs = [feature.id]
    state.applyCacheRecomputes(.all)
    #expect(state.sidebarSelectionSlice.rows.first?.isPinned == false)

    state.sidebarItems[id: feature.id]?.isPinned = true
    let action = RepositoriesFeature.Action.pinWorktree(feature.id)
    #expect(action.cacheInvalidations.contains(.sidebarSelectionSlice))
    state.applyCacheRecomputes(action.cacheInvalidations)

    #expect(state.sidebarSelectionSlice.rows.first?.isPinned == true)
  }

  @Test func groupSwitchesAndFilterArmSidebarStructureRecompute() {
    #expect(RepositoriesFeature.Action.sidebarNestByBranchChanged.cacheInvalidations.contains(.sidebarStructure))
    #expect(
      RepositoriesFeature.Action.setStatusFilter(.failed).cacheInvalidations.contains(.sidebarStructure))
  }

  @Test func unreadFirstArmsSidebarStructureRecompute() {
    #expect(
      RepositoriesFeature.Action.setMoveNotifiedWorktreeToTop(true).cacheInvalidations.contains(.sidebarStructure))
  }

  @Test func sectionSortChangedArmsSidebarStructureRecompute() {
    let action = RepositoriesFeature.Action.sidebarSectionSortChanged
    #expect(action.cacheInvalidations.contains(.sidebarStructure))
    #expect(!action.cacheInvalidations.contains(.sidebarSelectionSlice))
  }

  @Test func mixedSelectionMenu() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let feature = makeWorktree(id: "/tmp/repo/wt", name: "feature", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main, feature])
    )
    let folderA = makeFolderRepository(path: "/tmp/folderA")
    let folderB = makeFolderRepository(path: "/tmp/folderB")
    let folderAID = Repository.folderWorktreeID(for: folderA.rootURL)
    let folderBID = Repository.folderWorktreeID(for: folderB.rootURL)
    var state = makeState(repositories: [repository, folderA, folderB])

    // As the bar below the list: the folder and the main worktree do not keep the worktree from going.
    state.sidebarSelectedWorktreeIDs = [main.id, feature.id, folderAID]
    state.applyCacheRecomputes(.sidebarSelectionSlice)
    let mixed = SidebarRowActions(rows: state.sidebarSelectionSlice.rows)
    #expect(mixed.pins.count == 3)
    #expect(Set(mixed.colours.map(\.id)) == [feature.id, folderAID])
    #expect(mixed.archives.map(\.id) == [feature.id])
    #expect(mixed.deletes.map(\.id) == [feature.id])
    #expect(!mixed.removesFolders)
    #expect(state.sidebarSelectionSlice.deleteTargets.map(\.worktreeID) == [feature.id])

    state.sidebarSelectedWorktreeIDs = [folderAID, folderBID]
    state.applyCacheRecomputes(.sidebarSelectionSlice)
    let folders = SidebarRowActions(rows: state.sidebarSelectionSlice.rows)
    #expect(folders.removesFolders)
    #expect(folders.deletes.count == 2)
    #expect(folders.archives.isEmpty)
    #expect(state.sidebarSelectionSlice.deleteTargets.count == 2)

    state.sidebarSelectedWorktreeIDs = [main.id]
    state.applyCacheRecomputes(.sidebarSelectionSlice)
    let mainOnly = SidebarRowActions(rows: state.sidebarSelectionSlice.rows)
    #expect(mainOnly.pins.count == 1)
    #expect(mainOnly.archives.isEmpty && mainOnly.deletes.isEmpty && mainOnly.colours.isEmpty)
  }

  // MARK: - Open-action resolution.

  /// Poisons the map so any write by the post-reduce hook is observable: the hook
  /// is pure, so the sentinel must survive every action.
  private static let poisonedOpenActionMap: [Repository.ID: OpenWorktreeAction] = [
    RepositoryID("/tmp/poison"): .xcode
  ]

  private struct OpenActionStorage {
    let settings = SettingsTestStorage()
    let local = RepositoryLocalSettingsTestStorage()
    let settingsFileURL = URL(fileURLWithPath: "/tmp/supacode-settings-\(UUID().uuidString).json")

    func apply(to values: inout DependencyValues) {
      values.settingsFileStorage = settings.storage
      values.settingsFileURL = settingsFileURL
      values.repositoryLocalSettingsStorage = local.storage
    }

    func seedSettingsFile(_ mutate: (inout SettingsFile) -> Void) {
      withDependencies {
        apply(to: &$0)
      } operation: {
        @Shared(.settingsFile) var settingsFile
        $settingsFile.withLock { mutate(&$0) }
      }
    }

    func seedLocalSettings(_ settings: RepositorySettings, repoRoot: URL) throws {
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      try local.save(
        encoder.encode(settings),
        at: SupacodePaths.repositorySettingsURL(for: repoRoot)
      )
    }
  }

  /// Precedence, in one pass off the reducer: the local `supacode.json` wins,
  /// then the global settings-file entry, then the global default editor, then
  /// the preferred installed default. A remote repo has no local file to read.
  @Test(.dependencies) func resolutionAppliesLocalThenGlobalThenDefaultPrecedence() async throws {
    let storage = OpenActionStorage()
    let localRoot = URL(fileURLWithPath: "/tmp/resolve-local")
    let globalRoot = URL(fileURLWithPath: "/tmp/resolve-global")
    let plainRoot = URL(fileURLWithPath: "/tmp/resolve-plain")
    let local = makeRepository(path: localRoot.path(percentEncoded: false))
    let global = makeRepository(path: globalRoot.path(percentEncoded: false))
    let plain = makeRepository(path: plainRoot.path(percentEncoded: false))

    var localSettings = RepositorySettings.default
    localSettings.openActionID = OpenWorktreeAction.zed.settingsID
    try storage.seedLocalSettings(localSettings, repoRoot: localRoot)

    var globalSettings = RepositorySettings.default
    globalSettings.openActionID = OpenWorktreeAction.finder.settingsID
    storage.seedSettingsFile {
      $0.global.defaultEditorID = OpenWorktreeAction.terminal.settingsID
      $0.repositories[globalRoot.path(percentEncoded: false)] = globalSettings
    }

    var state = makeState(repositories: [local, global, plain])
    state.installedOpenActions = [.cursor, .zed, .terminal, .finder]
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      storage.apply(to: &$0)
    }

    // The settings-file entry and the default editor are already in memory, so the seed
    // answers for them at once. Only the repository whose `supacode.json` overrides both
    // has to wait for the disk.
    await store.send(.resolveOpenActions) {
      $0.openActionByRepositoryID = [
        local.id: .terminal,
        global.id: .finder,
        plain.id: .terminal,
      ]
    }
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID[local.id] = .zed
    }
    await store.finish()
  }

  /// A remote repo's `rootURL` points at the remote host's path: reading a local
  /// `supacode.json` there would resolve some unrelated local directory.
  @Test(.dependencies) func resolutionNeverReadsLocalSettingsForRemoteRepositories() async {
    let storage = OpenActionStorage()
    let localRepo = makeRepository(path: "/tmp/resolve-mixed-local")
    let remoteConfig = TestRemoteRepo(host: RemoteHost(alias: "devbox"), remotePath: "/home/me/proj")
    let remoteWorktree = RepositoriesFeature.remoteMainWorktree(config: remoteConfig)
    let remoteRepo = Repository(
      id: RepositoriesFeature.remoteRepositoryID(for: remoteConfig),
      rootURL: URL(fileURLWithPath: remoteConfig.normalizedRemotePath),
      name: remoteConfig.resolvedDisplayName,
      worktrees: IdentifiedArray(uniqueElements: [remoteWorktree]),
      isGitRepository: true,
      host: remoteConfig.host
    )
    storage.seedSettingsFile { $0.global.defaultEditorID = OpenWorktreeAction.terminal.settingsID }

    var state = makeState(repositories: [localRepo, remoteRepo])
    state.installedOpenActions = [.cursor, .terminal, .finder]
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      storage.apply(to: &$0)
    }

    // Both seed to the default editor from memory, and the pass confirms it.
    await store.send(.resolveOpenActions) {
      $0.openActionByRepositoryID = [
        localRepo.id: .terminal,
        remoteRepo.id: .terminal,
      ]
    }
    await store.receive(\.openActionsResolved)
    await store.finish()

    // Exactly one probe: the local repo's. The remote repo never touches disk.
    #expect(storage.local.loadCount == 1)
    #expect(storage.local.saveCount == 0)
  }

  /// Nothing watches `supacode.json`, so a pass that skipped repositories already in
  /// the map would never revisit them: an agent or a `git pull` inside a Supacode
  /// terminal rewrites that file with no app activation to catch it. Every pass
  /// re-reads every repository, and an unchanged result writes nothing.
  @Test(.dependencies) func everyPassRereadsEveryRepositoryAndWritesOnlyWhatChanged() async {
    let storage = OpenActionStorage()
    let repoA = makeRepository(path: "/tmp/roster-a")
    let repoB = makeRepository(path: "/tmp/roster-b")
    storage.seedSettingsFile { $0.global.defaultEditorID = OpenWorktreeAction.finder.settingsID }

    var state = makeState(repositories: [repoA, repoB])
    state.installedOpenActions = [.cursor, .terminal, .finder]
    state.openActionByRepositoryID = [repoA.id: .cursor]
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      storage.apply(to: &$0)
    }

    // `repoA` is already in the map, and is re-read anyway: its stale entry gives way
    // to what the file actually says.
    await store.send(.resolveOpenActions) {
      // `repoB` had no entry, so the seed answers for it from the default editor.
      $0.openActionByRepositoryID[repoB.id] = .finder
    }
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID[repoA.id] = .finder
    }
    #expect(storage.local.loadCount == 2)

    // A re-read that changes nothing still lands, but writes nothing: no state
    // mutation here means it never churns the map's observers.
    storage.local.resetCounts()
    await store.send(.resolveOpenActions)
    await store.receive(\.openActionsResolved)
    #expect(storage.local.loadCount == 2)
    await store.finish()
  }

  /// `@Shared` references are cached, and anything holding one strongly pins the value
  /// it loaded (every live `WorktreeTerminalState` holds a reader for its repository).
  /// `subscribe` is a no-op, so nothing re-loads it: resolving through the cache would
  /// keep serving the value from when that terminal opened, and re-reading the file is
  /// the entire point of the pass. It has to reach the file even so.
  @Test(.dependencies) func resolutionRereadsTheFileEvenWhileAReaderHoldsTheCachedValue() async {
    let storage = OpenActionStorage()
    let repoRoot = URL(fileURLWithPath: "/tmp/pinned-repo")
    let repo = makeRepository(path: repoRoot.path(percentEncoded: false))
    storage.seedSettingsFile { $0.global.defaultEditorID = OpenWorktreeAction.finder.settingsID }

    var localSettings = RepositorySettings.default
    localSettings.openActionID = OpenWorktreeAction.cursor.settingsID
    try? storage.seedLocalSettings(localSettings, repoRoot: repoRoot)

    var state = makeState(repositories: [repo])
    state.installedOpenActions = [.cursor, .zed, .finder]
    let store = TestStore(initialState: state) {
      RepositoriesFeature()
    } withDependencies: {
      storage.apply(to: &$0)
    }

    // Stand in for the worktree's terminal: hold the reference for the whole test, so
    // the cache entry stays alive exactly as it does in the app.
    let pinned = withDependencies {
      storage.apply(to: &$0)
    } operation: {
      SharedReader(wrappedValue: RepositorySettings.default, .repositorySettings(repoRoot))
    }
    #expect(pinned.wrappedValue.openActionID == OpenWorktreeAction.cursor.settingsID)

    // An agent rewrites `supacode.json`. The held reader still reports Cursor.
    localSettings.openActionID = OpenWorktreeAction.zed.settingsID
    try? storage.seedLocalSettings(localSettings, repoRoot: repoRoot)
    #expect(pinned.wrappedValue.openActionID == OpenWorktreeAction.cursor.settingsID)

    // The seed cannot see `supacode.json`, so it answers with the default editor and the
    // pass corrects it from the file.
    await store.send(.resolveOpenActions) {
      $0.openActionByRepositoryID = [repo.id: .finder]
    }
    await store.receive(\.openActionsResolved) {
      $0.openActionByRepositoryID[repo.id] = .zed
    }
    await store.finish()
  }

  /// A repository can leave the roster while the pass is in flight: the post-reduce
  /// prune has already run by the time the result lands, and nothing prunes again, so
  /// a resurrected key would sit in the map owned by no repository.
  @Test(.dependencies) func resolutionNeverResurrectsARepositoryThatLeftTheRoster() async {
    let repoA = makeRepository(path: "/tmp/ghost-a")
    let removed = makeRepository(path: "/tmp/ghost-removed")
    var state = makeState(repositories: [repoA])
    state.openActionByRepositoryID = [repoA.id: .zed]
    let store = TestStore(initialState: state) { RepositoriesFeature() }

    await store.send(.openActionsResolved([repoA.id: .cursor, removed.id: .finder])) {
      $0.openActionByRepositoryID[repoA.id] = .cursor
    }
  }

  /// The roster reconcile the post-reduce hook still owns: pruning is pure, so it
  /// stays in the reducer while resolution moved to the effect.
  @Test func postReduceHookPrunesEntriesForDroppedRepositories() {
    let repoA = makeRepository(path: "/tmp/prune-a")
    let repoB = makeRepository(path: "/tmp/prune-b")
    var state = makeState(repositories: [repoA, repoB])
    state.openActionByRepositoryID = [repoA.id: .zed, repoB.id: .finder]

    state.repositories.remove(id: repoB.id)
    state.applyCacheRecomputes(
      RepositoriesFeature.Action.repositoriesLoaded([], failures: [], roots: [], animated: false)
        .cacheInvalidations
    )

    #expect(state.openActionByRepositoryID == [repoA.id: .zed])
  }

  /// The invalidation table is what arms resolution, so lock every arm that can
  /// change one of the map's inputs: the roster, the installed editors, the settings.
  @Test func everyArmThatCanChangeTheMapArmsResolution() {
    let arms: [RepositoriesFeature.Action] = [
      .repositoriesLoaded([], failures: [], roots: [], animated: false),
      .openRepositoriesFinished([], failures: [], invalidRoots: [], roots: []),
      .repositoryRemovalCompleted("/tmp/repo", outcome: .success, selectionWasRemoved: false),
      .repositoriesRemoved(["/tmp/repo"], selectionWasRemoved: false),
      .removeFailedRepository("/tmp/repo"),
      .remoteRepositoryResolved(
        repositoryID: "/tmp/repo",
        repository: makeRepository(path: "/tmp/repo"),
        failureMessage: nil
      ),
      .setInstalledOpenActions([.cursor, .finder]),
      .openActionSettingsChanged,
    ]
    for action in arms {
      #expect(action.cacheInvalidations.contains(.openActionResolution))
    }
  }

  @Test func perLeafTicksAndContextMenuOpenNeverArmOpenActionResolution() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let feature = makeWorktree(id: "/tmp/repo/wt", name: "feature", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main, feature])
    )
    var state = makeState(repositories: [repository])

    let actions: [RepositoriesFeature.Action] = [
      .sidebarItems(.element(id: feature.id, action: .agentSnapshotChanged(.init(isWorking: true)))),
      .sidebarItems(.element(id: feature.id, action: .diffStatsChanged(added: 3, removed: 1))),
      .sidebarItems(.element(id: feature.id, action: .dragSessionChanged(isDragging: true))),
      .contextMenuOpenWorktree(feature.id, .finder),
      .pinWorktree(feature.id),
    ]

    for action in actions {
      state.openActionByRepositoryID = Self.poisonedOpenActionMap
      #expect(!action.cacheInvalidations.contains(.openActionResolution))
      state.applyCacheRecomputes(action.cacheInvalidations)
      #expect(state.openActionByRepositoryID == Self.poisonedOpenActionMap)
    }
  }

  /// The regression lock: the post-reduce hook is pure. Resolving an open action
  /// reads a `supacode.json` per repository, and doing that from the reducer is
  /// what hung the app on right-click (#657).
  @Test(.dependencies) func postReduceHookPerformsNoSettingsIO() {
    let storage = OpenActionStorage()
    let repoA = makeRepository(path: "/tmp/pure-a")
    let repoB = makeRepository(path: "/tmp/pure-b")
    storage.seedSettingsFile { $0.global.defaultEditorID = OpenWorktreeAction.finder.settingsID }

    withDependencies {
      storage.apply(to: &$0)
    } operation: {
      var state = makeState(repositories: [repoA, repoB])
      state.installedOpenActions = [.cursor, .finder]
      storage.local.resetCounts()
      storage.settings.resetCounts()

      // Every bit, including the ones a roster change and a settings change declare.
      let invalidations: [CacheInvalidations] = [
        .all,
        .allSidebar,
        .openActionResolution,
        RepositoriesFeature.Action.repositoriesLoaded([], failures: [], roots: [], animated: false)
          .cacheInvalidations,
        RepositoriesFeature.Action.setInstalledOpenActions([.cursor]).cacheInvalidations,
        RepositoriesFeature.Action.openActionSettingsChanged.cacheInvalidations,
      ]
      for invalidation in invalidations {
        state.applyCacheRecomputes(invalidation)
      }

      #expect(storage.local.loadCount == 0)
      #expect(storage.local.saveCount == 0)
      #expect(storage.settings.loadCount == 0)
      #expect(storage.settings.saveCount == 0)
      // The map is untouched by the hook; only `.openActionsResolved` writes it.
      #expect(state.openActionByRepositoryID.isEmpty)
    }
  }

  // MARK: - Delete confirmations.

  @Test func deleteConfirmationsInvalidateEveryRowDerivedCache() {
    // Both confirm handlers seed `removingRepositoryIDs` and call `syncSidebar`,
    // which flips a pending row's lifecycle to `.deleting`.
    let targets = [
      RepositoriesFeature.DeleteWorktreeTarget(worktreeID: "/tmp/repo/wt", repositoryID: "/tmp/repo")
    ]
    let confirmItems = RepositoriesFeature.Action.confirmDeleteSidebarItems(targets, disposition: .folderUnlink)
    let confirmRepository = RepositoriesFeature.Action.confirmDeleteRepository("/tmp/repo")
    #expect(confirmItems.cacheInvalidations == .allSidebar)
    #expect(confirmRepository.cacheInvalidations == .allSidebar)

    // The answer itself only clears the question and forwards.
    let remove = RepositoriesFeature.Action.removalQuestion(.presented(.remove))
    #expect(remove.cacheInvalidations.isEmpty)
  }

  @Test func reconcileMirrorsAttachedAndWorkingDirectoryPathOntoTheLeaf() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let detached = Worktree(
      id: WorktreeID("/tmp/repo/wt"),
      name: "wt",
      detail: "",
      workingDirectory: URL(fileURLWithPath: "/tmp/repo/wt"),
      repositoryRootURL: repoRoot,
      isAttached: false
    )
    let host = RemoteHost(alias: "devbox")
    let remote = Worktree(
      location: .remote(host, workingDirectory: "/home/me/proj", repositoryRoot: "/home/me/proj"),
      kind: .git,
      name: "main",
      detail: ""
    )
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main, detached])
    )
    let remoteRepository = Repository(
      location: .remote(host, path: "/home/me/proj"),
      kind: .git,
      name: "proj",
      worktrees: IdentifiedArray(uniqueElements: [remote])
    )
    let state = makeState(repositories: [repository, remoteRepository])

    #expect(state.sidebarItems[id: detached.id]?.isAttached == false)
    #expect(state.sidebarItems[id: detached.id]?.workingDirectoryPath == "/tmp/repo/wt")
    #expect(state.sidebarItems[id: main.id]?.isAttached == true)
    // The remote row keeps the remote path verbatim: the context menu hands it to
    // the editor's Remote-SSH argv, so it must not round-trip through a URL.
    #expect(state.sidebarItems[id: remote.id]?.workingDirectoryPath == "/home/me/proj")
    #expect(state.sidebarItems[id: remote.id]?.host == host)

    // The context row is the menu's only input, so it must carry them through.
    guard let leaf = state.sidebarItems[id: remote.id] else {
      Issue.record("Missing leaf for the remote row.")
      return
    }
    let contextRow = SidebarContextRow(leaf)
    #expect(contextRow.workingDirectoryPath == "/home/me/proj")
    #expect(contextRow.host == host)
    #expect(contextRow.isAttached)
  }

  @Test func archiveTargetsExcludeMainWorktreeAndNonIdleRows() {
    let repoRoot = URL(fileURLWithPath: "/tmp/repo")
    let main = makeMainWorktree(repoRoot: repoRoot)
    let idle = makeWorktree(id: "/tmp/repo/idle", name: "idle", repoRoot: repoRoot)
    let busy = makeWorktree(id: "/tmp/repo/busy", name: "busy", repoRoot: repoRoot)
    let repository = Repository(
      id: RepositoryID(repoRoot.path(percentEncoded: false)),
      rootURL: repoRoot,
      name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [main, idle, busy])
    )
    var state = makeState(repositories: [repository])
    state.sidebarItems[id: busy.id]?.lifecycle = .archiving
    state.sidebarSelectedWorktreeIDs = [main.id, idle.id, busy.id]

    state.applyCacheRecomputes(.sidebarSelectionSlice)

    // Both spare the main worktree and the non-idle row.
    #expect(state.sidebarSelectionSlice.archiveTargets.map(\.worktreeID) == [idle.id])
    #expect(state.sidebarSelectionSlice.deleteTargets.map(\.worktreeID) == [idle.id])
  }

  @Test func rowsInAClosedRepositoryAreNoTargetsOfSeveral() {
    let root = URL(fileURLWithPath: "/tmp/repo")
    let worktrees = ["a", "b"].map { makeWorktree(id: "/tmp/repo/\($0)", name: $0, repoRoot: root) }
    let repository = Repository(
      id: RepositoryID("/tmp/repo"), rootURL: root, name: "repo",
      worktrees: IdentifiedArray(uniqueElements: [makeMainWorktree(repoRoot: root)] + worktrees))
    var state = makeState(repositories: [repository])
    state.reconcileSidebarForTesting()
    state.sidebarSelectedWorktreeIDs = Set(worktrees.map(\.id))
    state.applyCacheRecomputes([.sidebarStructure, .sidebarSelectionSlice])
    #expect(state.sidebarSelectionSlice.deleteTargets.count == 2)

    state.$sidebar.withLock { $0.sections[repository.id, default: .init()].collapsed = true }
    state.applyCacheRecomputes(.sidebarStructure)
    #expect(state.sidebarSelectionSlice.rows.isEmpty)
    #expect(state.sidebarSelectionSlice.archiveTargets.isEmpty)
    #expect(state.sidebarSelectionSlice.deleteTargets.isEmpty)
  }
}
