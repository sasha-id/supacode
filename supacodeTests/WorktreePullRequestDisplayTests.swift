import Testing

@testable import supacode

@MainActor
struct WorktreePullRequestDisplayTests {
  @Test func showsThePullRequestOfTheBranch() {
    #expect(shown(headRefName: "feature")?.number == 1)
  }

  @Test func showsAPullRequestWithoutABranchName() {
    #expect(shown(headRefName: nil)?.number == 1)
  }

  @Test func hidesThePullRequestOfAnotherBranch() {
    #expect(shown(headRefName: "other") == nil)
  }

  @Test func showsNothingWithoutAPullRequest() {
    #expect(WorktreePullRequestDisplay(worktreeName: "feature", pullRequest: nil).pullRequest == nil)
  }

  private func shown(headRefName: String?) -> ForgePullRequest? {
    let pullRequest = ForgePullRequest(
      number: 1,
      title: "PR",
      state: .open,
      additions: 0,
      deletions: 0,
      isDraft: false,
      reviewDecision: nil,
      mergeable: nil,
      mergeStateStatus: nil,
      updatedAt: nil,
      mergedAt: nil,
      url: "https://example.com/pull/1",
      headRefName: headRefName,
      baseRefName: "main",
      commitsCount: 1,
      authorLogin: "khoi",
      statusCheckRollup: nil,
      mergeQueueEntry: nil
    )
    return WorktreePullRequestDisplay(worktreeName: "feature", pullRequest: pullRequest).pullRequest
  }
}
