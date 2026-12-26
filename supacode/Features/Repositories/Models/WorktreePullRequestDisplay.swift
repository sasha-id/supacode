/// The pull request of a worktree, unless its branch is another one by now.
struct WorktreePullRequestDisplay {
  let pullRequest: ForgePullRequest?

  init(worktreeName: String, pullRequest: ForgePullRequest?) {
    let matchesWorktree =
      if let pullRequest {
        pullRequest.headRefName == nil || pullRequest.headRefName == worktreeName
      } else {
        false
      }
    self.pullRequest = matchesWorktree ? pullRequest : nil
  }
}
