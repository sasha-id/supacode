import ComposableArchitecture
import Foundation
import SupacodeSettingsFeature
import SupacodeSettingsShared

extension ArchivedWorktreesClient {
  private nonisolated static let checkTimeout: Duration = .seconds(2)
  private nonisolated static let checksAtOnce = 4

  @MainActor static func live(state: @escaping @MainActor @Sendable () -> AppFeature.State?) -> Self {
    ArchivedWorktreesClient(
      load: { state().map { archivedWorktrees(in: $0.repositories) } ?? [] },
      losses: { ids in
        guard let state = state() else { return [:] }
        let worktrees = ids.compactMap { state.repositories.worktree(for: WorktreeID($0)) }
        let found = await check(worktrees, deletesBranch: state.settings.deleteBranchOnDeleteWorktree)
        let all = ids.map { ($0, found[$0] ?? ArchivedDeletionQuestion.unchecked) }
        return Dictionary(all) { first, _ in first }
      })
  }

  /// What `autoDeleteExpiredArchivedWorktrees` takes, and what it will take once its repository is loaded.
  @MainActor static func archivedWorktrees(in state: RepositoriesFeature.State) -> [ArchivedWorktree] {
    state.sidebar.archivedWorktrees.compactMap { archived in
      let repository = state.repositories[id: archived.repositoryID]
      let worktree = repository?.worktrees[id: archived.worktreeID]
      guard repository?.kind != .folder, worktree?.isMainWorktree != true else { return nil }
      return ArchivedWorktree(
        id: archived.worktreeID.rawValue,
        name: worktree?.name ?? URL(filePath: archived.worktreeID.rawValue).lastPathComponent,
        repositoryName: state.repositoryName(for: archived.repositoryID)
          ?? URL(filePath: archived.repositoryID.rawValue).lastPathComponent,
        color: repository.flatMap { state.sidebar.customColor(for: $0) },
        archivedAt: archived.archivedAt)
    }
  }

  /// Leaves out what Git did not answer for within two seconds.
  @MainActor private static func check(
    _ worktrees: [Worktree], deletesBranch: Bool
  ) async -> [ArchivedWorktree.ID: String] {
    // Branches deleted together do not keep each other's commits.
    let branches = Dictionary(grouping: deletesBranch ? worktrees : [], by: \.repositoryRootURL)
      .mapValues { $0.map(\.name) }
    let checks = worktrees.map { worktree in
      (worktree: worktree, client: worktree.host.map { GitClientDependency.ssh(host: $0) } ?? .liveValue)
    }
    return await withTaskGroup(of: (ArchivedWorktree.ID, String?)?.self) { group in
      var waiting = checks[...]
      func startNext() {
        guard let (worktree, client) = waiting.popFirst() else { return }
        let deletedBranches = branches[worktree.repositoryRootURL] ?? []
        group.addTask {
          let details = try? await client.deletionDetails(worktree, deletedBranches)
          return (worktree.id.rawValue, details.map(words))
        }
      }
      for _ in 0..<checksAtOnce { startNext() }
      group.addTask {
        try? await Task.sleep(for: checkTimeout)
        return nil
      }
      var losses: [ArchivedWorktree.ID: String] = [:]
      var open = checks.count
      while open > 0, case .some(.some((let id, let words))) = await group.next() {
        losses[id] = words
        open -= 1
        startNext()
      }
      group.cancelAll()
      return losses
    }
  }

  nonisolated static func words(for details: DeletionDetails) -> String {
    func counted(_ count: Int, _ noun: String) -> String { "\(count) \(noun)\(count == 1 ? "" : "s")" }
    var parts: [String] = []
    if details.changedFiles.count > 0 { parts.append(counted(details.changedFiles.count, "changed file")) }
    if details.unpushedCommits.count > 0 {
      parts.append(counted(details.unpushedCommits.count, "commit") + " not pushed")
    }
    if details.hasUncheckedSubmodules { parts.append("submodules not checked") }
    return parts.isEmpty ? "all committed" : parts.joined(separator: ", ")
  }
}
