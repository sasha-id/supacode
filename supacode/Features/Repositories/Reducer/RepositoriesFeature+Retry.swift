import ComposableArchitecture
import Foundation
import OrderedCollections
import SupacodeSettingsShared

extension RepositoriesFeature {
  /// Loading one unavailable repository again, and git itself.
  var retryReducer: some Reducer<State, Action> {
    Reduce { state, action in
      switch action {
      case .retryRepository(let repositoryID):
        return retry(repositoryID, state: &state)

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
      return Self.requestRemoteRepository(repositoryID, host: host, remotePath: remotePath)
    }
    guard let root = state.localRoot(of: repositoryID) else { return .none }
    state.markRetried(repositoryID, at: now)
    state.localRetriesSinceLoad.insert(repositoryID)
    return .run { send in
      let result = await loadRepositoriesData([root])
      if let environmentError = result.environmentError {
        await send(.gitEnvironmentChanged(environmentError))
      }
      // With neither of them git itself is blocked, which the card says.
      await send(
        .remoteRepositoryResolved(
          repositoryID: repositoryID, repository: result.repositories.first,
          failureMessage: result.failures.first?.message))
    }
    .cancellable(id: CancelID.repositoryRequest(repositoryID), cancelInFlight: true)
  }

  static func requestRemoteRepository(
    _ repositoryID: Repository.ID, host: RemoteHost, remotePath: String
  ) -> Effect<Action> {
    .run { send in
      let loaded = await loadRemoteRepository(host: host, remotePath: remotePath, repoID: repositoryID)
      await send(
        .remoteRepositoryResolved(
          repositoryID: repositoryID, repository: loaded.repository, failureMessage: loaded.failure?.message))
    }
    .cancellable(id: CancelID.repositoryRequest(repositoryID), cancelInFlight: true)
  }

  /// A full load that begins now answers for every local repository.
  func stopLocalRetries(_ state: inout State) -> Effect<Action> {
    let stopped = state.localRetriesSinceLoad
    guard !stopped.isEmpty else { return .none }
    state.localRetriesSinceLoad = []
    return .merge(stopped.map { .cancel(id: CancelID.repositoryRequest($0)) })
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

  /// Read before the sidebar loses or moves what it knows about `repositoryID`.
  func forgetRemoteTerminals(of repositoryID: Repository.ID) -> Effect<RepositoriesFeature.Action> {
    .send(.delegate(.remoteRepositoryForgotten(repositoryID, worktreeIDs: remoteWorktreeIDs(of: repositoryID))))
  }

  /// Read before the repository and what the sidebar knows about it are gone.
  func endRemoteTerminals(of repositoryID: Repository.ID) -> Effect<RepositoriesFeature.Action> {
    guard let repository = repositories[id: repositoryID], let host = repository.host else { return .none }
    let worktreeIDs = remoteWorktreeIDs(of: repositoryID).union(repository.worktrees.ids)
    return .send(.delegate(.remoteRepositoryRemoved(host: host, worktreeIDs: worktreeIDs)))
  }

  private func remoteWorktreeIDs(of repositoryID: Repository.ID) -> Set<Worktree.ID> {
    let buckets = sidebar.sections[repositoryID]?.buckets.values.map(\.items.keys) ?? []
    return Set(buckets.joined()).union([WorktreeID(repositoryID.rawValue)])
  }

  /// The answer of a full load, without what a retry begun after it knows better.
  func keepingNewerRetries(
    _ loaded: [Repository], failures: [RepositoriesFeature.LoadFailure], roots: [URL]
  ) -> (repositories: [Repository], failures: [RepositoriesFeature.LoadFailure]) {
    guard !localRetriesSinceLoad.isEmpty else { return (loaded, failures) }
    let rootIDs = Set(roots.map { RepositoryID($0.standardizedFileURL.path(percentEncoded: false)) })
    let newer = localRetriesSinceLoad.intersection(rootIDs)
    let keptFailures = newer.compactMap { id in
      loadFailuresByID[id].map { RepositoriesFeature.LoadFailure(rootID: id, message: $0) }
    }
    return (
      loaded.filter { !newer.contains($0.id) } + repositories.filter { newer.contains($0.id) },
      failures.filter { !newer.contains($0.rootID) } + keptFailures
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
