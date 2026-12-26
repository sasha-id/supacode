import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

/// Shared preamble for forge-backed user actions: resolve the repository's
/// forge, check its CLI, and surface one vocabulary-correct message on failure.
nonisolated enum ForgeDispatch {
  /// `id` names the worktree, so that the message leads there.
  @MainActor
  static func failure(_ title: String, _ detail: String, id: SidebarMessage.ID) -> RepositoriesFeature.Action {
    .showMessage(.failure(title, id: id, detail: detail, action: id.worktreeID.map { .showWorktree($0) }))
  }

  @MainActor
  static func resolve(
    registry: ForgeRegistry,
    worktree: Worktree,
    send: Send<RepositoriesFeature.Action>,
    id: SidebarMessage.ID,
    unavailableAction: String
  ) async -> (ForgeClient, ForgeCapabilities)? {
    guard
      let forgeID = await registry.resolveForgeID(worktree.repositoryRootURL, worktree.host),
      let forge = registry.client(forgeID),
      let capabilities = registry.capabilities(forgeID)
    else {
      await send(
        failure(
          "No git forge configured",
          "Supacode could not resolve a git forge for this repository. "
            + "Check the repository's forge setting and that the forge is enabled in Git Forges settings.", id: id))
      return nil
    }
    let vocabulary = capabilities.vocabulary
    guard await forge.isAvailable() else {
      await send(
        failure(
          "\(vocabulary.destinationName) CLI not found",
          "Install `\(vocabulary.cliName)` to \(unavailableAction).", id: id))
      return nil
    }
    return (forge, capabilities)
  }

  /// What differs between the two CI actions.
  struct FailingRunCopy {
    let id: SidebarMessage.ID
    let inProgressToast: String
    let noFailingRunMessage: String
  }

  /// The run a check's link names, if the link belongs to the pull request's own project.
  static func runID(ofCheckAt link: String, project: ForgeProjectRef?) -> Int? {
    guard let project, link.hasPrefix("https://\(project.host)/\(project.path)/") else { return nil }
    return link.firstMatch(of: #//(?:actions/runs|pipelines)/(\d+)/#).flatMap { Int($0.1) }
  }

  /// Shared preamble for the CI actions: `knownRunID`, else the latest failing run, nil after
  /// the relevant message, or a thrown fetch error for the caller's
  /// own failure message.
  @MainActor
  static func resolveFailingRun(
    forge: ForgeClient,
    worktreeRoot: URL,
    target: (branchName: String, knownRunID: Int?),
    copy: FailingRunCopy,
    send: Send<RepositoriesFeature.Action>
  ) async throws -> Int? {
    if let knownRunID = target.knownRunID {
      await send(.showMessage(.progress(copy.inProgressToast, id: copy.id)))
      return knownRunID
    }
    guard !target.branchName.isEmpty else {
      await send(
        failure("Branch name unavailable", "Supacode could not determine the pull request branch.", id: copy.id))
      return nil
    }
    await send(.showMessage(.progress(copy.inProgressToast, id: copy.id)))
    guard let run = try await forge.latestRun(worktreeRoot, target.branchName) else {
      await send(
        failure(
          "No workflow runs found",
          "Supacode could not find any workflow runs for this branch.", id: copy.id))
      return nil
    }
    guard run.conclusion?.lowercased() == "failure" else {
      await send(failure("No failing workflow run", copy.noFailingRunMessage, id: copy.id))
      return nil
    }
    return run.databaseId
  }
}
