import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import IdentifiedCollections
import Sharing
import SupacodeSettingsShared
import Testing

@testable import supacode

/// Coverage for the input-signature gate in front of
/// `recomputeSidebarStructureIfChanged()`. Each case blanks the cached
/// structure first: only a rerun of the walk can put it back, so the cached
/// value after the call says whether the gate let the walk run.
@MainActor
struct SidebarStructureInputsTests {
  private static let repoRoot = URL(fileURLWithPath: "/tmp/inputs-repo")
  private static let worktreeID = WorktreeID("/tmp/inputs-repo/wt-feature")

  private func makeState() -> RepositoriesFeature.State {
    let main = Worktree(
      id: WorktreeID(Self.repoRoot.path(percentEncoded: false)),
      name: "main",
      detail: "",
      workingDirectory: Self.repoRoot,
      repositoryRootURL: Self.repoRoot
    )
    let feature = Worktree(
      id: Self.worktreeID,
      name: "feature",
      detail: "",
      workingDirectory: URL(fileURLWithPath: Self.worktreeID.rawValue),
      repositoryRootURL: Self.repoRoot
    )
    let repository = Repository(
      id: RepositoryID(Self.repoRoot.path(percentEncoded: false)),
      rootURL: Self.repoRoot,
      name: "inputs-repo",
      worktrees: IdentifiedArray(uniqueElements: [main, feature])
    )
    var state = RepositoriesFeature.State(reconciledRepositories: [repository])
    state.isInitialLoadComplete = true
    state.recomputeSidebarStructureIfChanged()
    return state
  }

  @Test func unchangedInputsSkipTheWalk() {
    withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      var state = makeState()
      #expect(state.sidebarStructure != .empty)

      state.sidebarStructure = .empty
      state.recomputeSidebarStructureIfChanged()

      #expect(state.sidebarStructure == .empty)
    }
  }

  @Test func aLeafTickTheWalkNeverReadsSkipsIt() {
    withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      var state = makeState()
      state.sidebarItems[id: Self.worktreeID]?.agentSnapshot.statuses = [
        .init(agent: .claude, surfaceID: UUID(), state: .init(.working))
      ]
      state.recomputeSidebarStructureIfChanged()

      // A second working agent leaves the row's status alone, and the walk
      // reads nothing else off the snapshot.
      state.sidebarStructure = .empty
      state.sidebarItems[id: Self.worktreeID]?.agentSnapshot.statuses.append(
        .init(agent: .codex, surfaceID: UUID(), state: .init(.working))
      )
      state.sidebarItems[id: Self.worktreeID]?.agentSnapshot.isWorking = true
      state.recomputeSidebarStructureIfChanged()

      #expect(state.sidebarStructure == .empty)
    }
  }

  @Test func aRowFieldTheWalkRendersRunsIt() {
    withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      var state = makeState()

      state.sidebarStructure = .empty
      state.sidebarItems[id: Self.worktreeID]?.customTitle = "renamed"
      state.recomputeSidebarStructureIfChanged()

      #expect(state.sidebarStructure != .empty)
      #expect(state.sidebarStructure.hotkeySlots.contains { $0.name == "renamed" })
    }
  }

  @Test func onlyAgentsAndTheSetOfRowsRebuildTheAgentOverview() {
    let projection = WorktreeRowProjection(
      surfaceIDs: [], isProgressBusy: true, hasUnseenNotifications: true, notifications: [])
    #expect(
      !SidebarItemFeature.Action.terminalProjectionChanged(projection).cacheInvalidations.contains(.agentOverview))
    #expect(SidebarItemFeature.Action.agentSnapshotChanged(.init()).cacheInvalidations.contains(.agentOverview))
    #expect(SidebarItemFeature.Action.lifecycleChanged(.idle).cacheInvalidations.contains(.agentOverview))
    #expect(CacheInvalidations.allSidebar.contains(.agentOverview))
    #expect(!RepositoriesFeature.Action.setStatusFilter(.all).cacheInvalidations.contains(.agentOverview))
  }

  /// The walk places rows, and a status without its group places none. The counts follow by themselves.
  @Test func aStatusFlipRunsItOnlyWhereItMovesTheRow() {
    withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      var state = makeState()
      state.showAtTop([.pinned])
      state.recomputeSidebarStructureIfChanged()

      state.sidebarStructure = .empty
      state.sidebarItems[id: Self.worktreeID]?.isProgressBusy = true
      state.recomputeSidebarStructureIfChanged()
      #expect(state.sidebarStructure == .empty)
      #expect(state.statusCounts[.working] == 1)

      state.sidebarItems[id: Self.worktreeID]?.isProgressBusy = false
      state.showAtTop([.pinned, .working])
      state.recomputeSidebarStructureIfChanged()
      state.sidebarStructure = .empty
      state.sidebarItems[id: Self.worktreeID]?.isProgressBusy = true
      state.recomputeSidebarStructureIfChanged()
      #expect(state.sidebarStructure != .empty)
    }
  }

  @Test func aSharedToggleFlipRunsIt() {
    withDependencies {
      $0.defaultAppStorage = .inMemory
    } operation: {
      var state = makeState()

      state.sidebarStructure = .empty
      @Shared(.sidebarSectionSort) var sectionSort
      $sectionSort.withLock { $0 = $0 == .alphabetical ? .manual : .alphabetical }
      state.recomputeSidebarStructureIfChanged()

      #expect(state.sidebarStructure != .empty)
    }
  }
}
