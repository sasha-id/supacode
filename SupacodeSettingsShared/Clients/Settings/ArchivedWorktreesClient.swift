import Dependencies
import Foundation

public nonisolated let secondsPerDay: TimeInterval = 86400

public nonisolated struct ArchivedWorktree: Equatable, Identifiable, Sendable {
  public let id: String
  public let name: String
  public let repositoryName: String
  public let color: RepositoryColor?
  public let archivedAt: Date

  public init(id: String, name: String, repositoryName: String, color: RepositoryColor? = nil, archivedAt: Date) {
    self.id = id
    self.name = name
    self.repositoryName = repositoryName
    self.color = color
    self.archivedAt = archivedAt
  }
}

/// The archived worktrees as settings need them for the question a shorter period asks. They live in
/// `@Shared(.sidebar)` and the repositories of the app module, so the app MUST override this in `supacodeApp`.
public nonisolated struct ArchivedWorktreesClient: Sendable {
  /// Everything the automatic deletion may take, also what is not loaded.
  public var load: @MainActor @Sendable () -> [ArchivedWorktree]
  /// What each of them loses, in a few words: "1 changed file", "all committed", "could not be checked".
  public var losses: @MainActor @Sendable (_ ids: [ArchivedWorktree.ID]) async -> [ArchivedWorktree.ID: String]

  public init(
    load: @escaping @MainActor @Sendable () -> [ArchivedWorktree],
    losses: @escaping @MainActor @Sendable ([ArchivedWorktree.ID]) async -> [ArchivedWorktree.ID: String]
  ) {
    self.load = load
    self.losses = losses
  }
}

extension ArchivedWorktreesClient: DependencyKey {
  public static let liveValue = ArchivedWorktreesClient(
    load: unimplemented("ArchivedWorktreesClient.load", placeholder: []),
    losses: unimplemented("ArchivedWorktreesClient.losses", placeholder: [:])
  )

  public static let testValue = liveValue
}

extension DependencyValues {
  public var archivedWorktreesClient: ArchivedWorktreesClient {
    get { self[ArchivedWorktreesClient.self] }
    set { self[ArchivedWorktreesClient.self] = newValue }
  }
}
