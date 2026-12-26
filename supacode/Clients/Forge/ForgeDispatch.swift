import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

/// Shared preamble for forge-backed user actions: resolve the repository's
/// forge, check its CLI, and surface one vocabulary-correct message on failure.
nonisolated enum ForgeDispatch {
  @MainActor
  static func resolve(
    registry: ForgeRegistry,
    repoRoot: URL,
    repoHost: RemoteHost?,
    send: Send<RepositoriesFeature.Action>,
    unavailableAction: String
  ) async -> (ForgeClient, ForgeCapabilities)? {
    guard
      let forgeID = await registry.resolveForgeID(repoRoot, repoHost),
      let forge = registry.client(forgeID),
      let capabilities = registry.capabilities(forgeID)
    else {
      await send(
        .showMessage(
          .failure(
            "No git forge configured",
            detail: "Supacode could not resolve a git forge for this repository. "
              + "Check the repository's forge setting and that the forge is enabled in Git Forges settings."
          ))
      )
      return nil
    }
    let vocabulary = capabilities.vocabulary
    guard await forge.isAvailable() else {
      await send(
        .showMessage(
          .failure(
            "\(vocabulary.destinationName) CLI not found",
            detail: "Install `\(vocabulary.cliName)` to \(unavailableAction)."
          ))
      )
      return nil
    }
    return (forge, capabilities)
  }

  /// Copy strings that differ between the two CI actions.
  struct FailingRunCopy {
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
      await send(.showMessage(.progress(copy.inProgressToast)))
      return knownRunID
    }
    guard !target.branchName.isEmpty else {
      await send(
        .showMessage(
          .failure(
            "Branch name unavailable",
            detail: "Supacode could not determine the pull request branch."
          ))
      )
      return nil
    }
    await send(.showMessage(.progress(copy.inProgressToast)))
    guard let run = try await forge.latestRun(worktreeRoot, target.branchName) else {
      await send(.dismissMessage(SidebarMessage.operationID))
      await send(
        .showMessage(
          .failure(
            "No workflow runs found",
            detail: "Supacode could not find any workflow runs for this branch."
          ))
      )
      return nil
    }
    guard run.conclusion?.lowercased() == "failure" else {
      await send(.dismissMessage(SidebarMessage.operationID))
      await send(
        .showMessage(
          .failure(
            "No failing workflow run",
            detail: copy.noFailingRunMessage
          ))
      )
      return nil
    }
    return run.databaseId
  }
}
