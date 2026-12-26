import ComposableArchitecture
import Foundation
import SupacodeSettingsShared

extension RepositoriesFeature {
  /// Loading one unavailable repository again, and git itself.
  var retryReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .retryRepository(let repositoryID):
        return retry(repositoryID, state: &state)

      case .localRetryFailed(let repositoryID, let message):
        // A full load that finished meanwhile knows better.
        guard state.retryingRepositoryIDs.remove(repositoryID) != nil else { return .none }
        state.loadFailuresByID[repositoryID] = message
        state.dropStaleFailedRepositorySelection()
        return .none

      case .retryGitEnvironment:
        state.gitRetriedAt = now
        return .send(.refreshWorktrees)

      default:
        return .none
      }
    }
  }

  private func retry(_ repositoryID: Repository.ID, state: inout State) -> Effect<Action> {
    guard state.loadFailuresByID[repositoryID] != nil,
      !state.retryingRepositoryIDs.contains(repositoryID)
    else { return .none }
    if let (host, remotePath) = Self.parseRemoteRoot(repositoryID.rawValue) {
      state.markRetried(repositoryID, at: now)
      return .run { send in
        let loaded = await Self.loadRemoteRepository(host: host, remotePath: remotePath, repoID: repositoryID)
        await send(
          .remoteRepositoryResolved(
            repositoryID: repositoryID, repository: loaded.repository, failureMessage: loaded.failure?.message))
      }
    }
    guard let root = state.localRoot(of: repositoryID) else { return .none }
    state.markRetried(repositoryID, at: now)
    return .run { send in
      let result = await loadRepositoriesData([root])
      if let environmentError = result.environmentError {
        await send(.gitEnvironmentChanged(environmentError))
      }
      if let repository = result.repositories.first {
        await send(
          .remoteRepositoryResolved(repositoryID: repositoryID, repository: repository, failureMessage: nil))
      } else {
        // Without a message git itself is blocked, which the card says.
        await send(.localRetryFailed(repositoryID, message: result.failures.first?.message))
      }
    }
  }
}

/// Why a repository cannot be used now, in the words of its row and its page.
nonisolated struct RepositoryProblem: Equatable {
  static let folderMissing = "Folder not found"
  static let unreadable = "Can’t read the worktrees"

  /// One line.
  let reason: String
  var detail: String?
  let mark: KitMark
  var isRetrying = false
  /// When the person last asked to try again.
  var retriedAt: Date?

  /// What the row says; for a minute also that it was tried.
  func line(now: Date) -> String {
    guard let retriedAt, now.timeIntervalSince(retriedAt) < 60 else { return reason }
    return "\(reason), tried just now"
  }

  static let waitingForGit = Self(reason: "Waiting for git", mark: .icon(.warning))

  static func unreachable(_ host: RemoteHost) -> String { "Can’t reach \(host.alias)" }
}

extension RepositoriesFeature.State {
  /// A load failure says the reason in its first line and what is known about it below.
  func problem(of repositoryID: Repository.ID) -> RepositoryProblem {
    let host = RepositoriesFeature.parseRemoteRoot(repositoryID.rawValue)?.host
    let failure = loadFailuresByID[repositoryID]
    // The refresh in the background keeps the last answer until it has a new one.
    if failure == nil || retryingRepositoryIDs.contains(repositoryID) {
      return RepositoryProblem(
        reason: host.map { "Connecting to \($0.alias)" } ?? "Trying again", mark: .status(.working), isRetrying: true)
    }
    let lines = (failure ?? "").split(maxSplits: 1, whereSeparator: \.isNewline)
    let reason = lines.first.map(String.init) ?? ""
    let isMissing = reason == RepositoryProblem.folderMissing
    return RepositoryProblem(
      reason: reason,
      detail: lines.count > 1 ? lines[1].prefix(600).trimmingCharacters(in: .whitespacesAndNewlines) : nil,
      mark: isMissing ? .status(.missing) : .icon(host == nil ? .warning : .offline),
      retriedAt: retriedAtByID[repositoryID]
    )
  }

  func localRoot(of repositoryID: Repository.ID) -> URL? {
    repositoryRoots.first { RepositoryID($0.standardizedFileURL.path(percentEncoded: false)) == repositoryID }
  }

  fileprivate mutating func markRetried(_ repositoryID: Repository.ID, at date: Date) {
    retriedAtByID[repositoryID] = date
    retryingRepositoryIDs.insert(repositoryID)
  }
}
