import ComposableArchitecture
import Foundation

/// Asks the machine the repository is on: `nil` is this one.
public nonisolated struct RepositorySettingsGitClient: Sendable {
  public var isBareRepository: @Sendable (URL, RemoteHost?) async throws -> Bool
  public var branchRefs: @Sendable (URL, RemoteHost?) async throws -> [String]
  public var automaticWorktreeBaseRef: @Sendable (URL, RemoteHost?) async -> String?

  public init(
    isBareRepository: @escaping @Sendable (URL, RemoteHost?) async throws -> Bool,
    branchRefs: @escaping @Sendable (URL, RemoteHost?) async throws -> [String],
    automaticWorktreeBaseRef: @escaping @Sendable (URL, RemoteHost?) async -> String?
  ) {
    self.isBareRepository = isBareRepository
    self.branchRefs = branchRefs
    self.automaticWorktreeBaseRef = automaticWorktreeBaseRef
  }
}

extension RepositorySettingsGitClient: DependencyKey {
  public static let liveValue = RepositorySettingsGitClient(
    isBareRepository: { try await Self.queries(on: $1).isBareRepository(for: $0) },
    branchRefs: { try await Self.queries(on: $1).branchRefs(for: $0) },
    automaticWorktreeBaseRef: { await Self.queries(on: $1).automaticWorktreeBaseRef(for: $0) }
  )

  private nonisolated static func queries(on host: RemoteHost?) -> GitReferenceQueries {
    GitReferenceQueries(
      shell: host.map { ShellClient.ssh(host: $0, extraOptions: SSHCommand.backgroundProbeOptions) } ?? .live)
  }

  public static let testValue = RepositorySettingsGitClient(
    isBareRepository: { _, _ in false },
    branchRefs: { _, _ in [] },
    automaticWorktreeBaseRef: { _, _ in nil }
  )
}

extension DependencyValues {
  public var repositorySettingsGitClient: RepositorySettingsGitClient {
    get { self[RepositorySettingsGitClient.self] }
    set { self[RepositorySettingsGitClient.self] = newValue }
  }
}
