import ComposableArchitecture
import Foundation
import SupacodeSettingsShared
import Testing

@testable import supacode

struct ForgeResolverTests {
  private let github = ForgeResolver.Candidate(
    id: .github,
    authenticatedHosts: ["github.com", "github.acme.com"],
    knownHostSubstrings: ["github"]
  )
  private let gitlab = ForgeResolver.Candidate(
    id: ForgeID(rawValue: "gitlab"),
    authenticatedHosts: ["gitlab.com", "git.acme.com"],
    knownHostSubstrings: ["gitlab"]
  )

  @Test func overrideWinsOverEverything() {
    let resolved = ForgeResolver.resolve(
      host: "github.com",
      override: "gitlab",
      candidates: [github, gitlab]
    )
    #expect(resolved == ForgeID(rawValue: "gitlab"))
  }

  @Test func noneOverrideDisablesResolution() {
    let resolved = ForgeResolver.resolve(
      host: "github.com",
      override: ForgeResolver.noneSettingsID,
      candidates: [github, gitlab]
    )
    #expect(resolved == nil)
  }

  @Test func unknownOverrideResolvesToNothing() {
    let resolved = ForgeResolver.resolve(
      host: "github.com",
      override: "bitbucket",
      candidates: [github, gitlab]
    )
    #expect(resolved == nil)
  }

  @Test func authenticatedHostMembershipBeatsSubstrings() {
    // A self-managed GitLab on a host with no identifying substring resolves
    // through the CLI's own authenticated-host set.
    let resolved = ForgeResolver.resolve(
      host: "git.acme.com",
      override: nil,
      candidates: [github, gitlab]
    )
    #expect(resolved == ForgeID(rawValue: "gitlab"))
  }

  @Test func knownHostSubstringIsTheFastPathFallback() {
    let resolved = ForgeResolver.resolve(
      host: "github.example.io",
      override: nil,
      candidates: [
        ForgeResolver.Candidate(id: .github, authenticatedHosts: [], knownHostSubstrings: ["github"]),
        gitlab,
      ]
    )
    #expect(resolved == .github)
  }

  @Test func hostsCompareCaseInsensitively() {
    let resolved = ForgeResolver.resolve(
      host: "GitHub.ACME.com",
      override: nil,
      candidates: [github, gitlab]
    )
    #expect(resolved == .github)
  }

  @Test func unknownHostNeverFallsBackToADefaultForge() {
    let resolved = ForgeResolver.resolve(
      host: "gerrit.internal.corp",
      override: nil,
      candidates: [
        ForgeResolver.Candidate(id: .github, authenticatedHosts: [], knownHostSubstrings: ["github"]),
        ForgeResolver.Candidate(
          id: ForgeID(rawValue: "gitlab"), authenticatedHosts: [], knownHostSubstrings: ["gitlab"]),
      ]
    )
    #expect(resolved == nil)
  }

  @Test func missingHostResolvesToNothing() {
    #expect(ForgeResolver.resolve(host: nil, override: nil, candidates: [github]) == nil)
    #expect(ForgeResolver.resolve(host: "", override: nil, candidates: [github]) == nil)
  }
}

struct ForgeCapabilitiesTests {
  @Test func githubVocabularyMatchesShippedStrings() {
    let vocabulary = ForgeVocabulary.github
    #expect(vocabulary.noun == "Pull Request")
    #expect(vocabulary.abbreviation == "PR")
    #expect(vocabulary.numberSigil == "#")
    #expect(vocabulary.ciNoun == "Checks")
    #expect(vocabulary.destinationName == "GitHub")
  }

  @Test func githubCapabilitiesOfferEveryMergeStrategy() {
    let capabilities = ForgeCapabilities.github
    #expect(capabilities.mergeStrategies == [.merge, .squash, .rebase])
    #expect(capabilities.canMarkReady)
    #expect(capabilities.canRerunChecks)
    #expect(capabilities.canCopyCIFailureLogs)
  }
}

struct ForgePullRequestProjectTests {
  @Test(arguments: [
    ("https://github.com/upstream/project/pull/42", "github.com", "upstream/project"),
    ("https://ghe.acme.com/pull/repo/pull/42", "ghe.acme.com", "pull/repo"),
    ("https://gitlab.com/group/sub/project/-/merge_requests/42", "gitlab.com", "group/sub/project"),
    ("https://git.acme.com:8443/group/project/merge_requests/42", "git.acme.com:8443", "group/project"),
  ])
  func projectComesFromTheWebURL(url: String, host: String, path: String) throws {
    let project = try pullRequest(url: url).project
    #expect(project.host == host)
    #expect(project.path == path)
  }

  @Test(arguments: ["", "https://github.com/pull/42", "https://github.com/a/b/c/pull/42", "https://github.com/a/b"])
  func unrecognizedURLThrowsInsteadOfGuessing(url: String) {
    #expect(throws: URLError.self) { try pullRequest(url: url).project }
  }

  @MainActor
  @Test func mergeCloseAndReadyRefuseAProjectOfAnotherForge() async throws {
    let root = URL(fileURLWithPath: "/tmp/repo")
    let githubProject = try pullRequest(url: "https://github.com/a/b/pull/42").project
    let gitlabProject = try pullRequest(url: "https://gitlab.com/a/b/-/merge_requests/42").project
    let cases: [(ForgeClient, ForgeProjectRef?)] = [
      (.github, gitlabProject), (.github, nil), (.gitlab, githubProject),
    ]
    let calls = LockIsolated(0)
    await withDependencies {
      $0[GithubCLIClient.self].mergePullRequest = { _, _, _, _, _ in calls.withValue { $0 += 1 } }
      $0[GithubCLIClient.self].closePullRequest = { _, _, _ in calls.withValue { $0 += 1 } }
      $0[GithubCLIClient.self].markPullRequestReady = { _, _, _ in calls.withValue { $0 += 1 } }
      $0[GitLabCLIClient.self].mergeMergeRequest = { _, _, _, _, _, _ in calls.withValue { $0 += 1 } }
      $0[GitLabCLIClient.self].closeMergeRequest = { _, _, _, _ in calls.withValue { $0 += 1 } }
      $0[GitLabCLIClient.self].markMergeRequestReady = { _, _, _, _ in calls.withValue { $0 += 1 } }
    } operation: {
      for (forge, project) in cases {
        await #expect(throws: (any Error).self) { try await forge.mergePullRequest(root, project, 42, .merge, "a1") }
        await #expect(throws: (any Error).self) { try await forge.closePullRequest(root, project, 42) }
        await #expect(throws: (any Error).self) { try await forge.markPullRequestReady(root, project, 42) }
      }
    }
    #expect(calls.value == 0)
  }

  private func pullRequest(url: String) -> ForgePullRequest {
    ForgePullRequest(
      number: 42, title: "PR", state: .open, additions: nil, deletions: nil, isDraft: false,
      reviewDecision: nil, mergeable: nil, mergeStateStatus: nil, updatedAt: nil, mergedAt: nil,
      url: url, headRefName: nil, baseRefName: nil, commitsCount: nil, authorLogin: nil,
      statusCheckRollup: nil, mergeQueueEntry: nil
    )
  }
}
